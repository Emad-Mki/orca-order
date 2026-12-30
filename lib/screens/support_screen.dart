import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../services/api_service.dart';
import '../services/public_app_content.dart';
import '../utils/entity_ids.dart';
import '../utils/permissions.dart';
import '../utils/app_toast.dart';
import 'contact_screen.dart';

class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key, required this.session});

  final Map<String, dynamic> session;

  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  final _descriptionController = TextEditingController();
  final _faqSearchController = TextEditingController();
  final _relatedDocumentIdController = TextEditingController();
  final _errorCodeController = TextEditingController();
  final _operationRequestIdController = TextEditingController();
  String _ticketType = 'bug';
  bool _includeDiagnostics = false;
  bool _includeOperationContext = false;
  String _relatedDocumentType = 'order';
  bool _sending = false;
  Map<String, dynamic>? _pendingTicketPayload;
  bool _loadingTickets = true;
  bool _loadingContent = true;
  String? _ticketError;
  String? _contentError;
  String? _contentCacheError;
  List<Map<String, dynamic>> _tickets = [];
  List<Map<String, dynamic>> _faq = [];
  Map<String, dynamic> _contact = {};
  Uint8List? _attachment;
  String? _attachmentName;
  bool get _ticketLocked => _sending || _pendingTicketPayload != null;

  bool get _isAdmin =>
      PermissionHelper.fromString(widget.session['role']?.toString() ?? '') ==
      AppRole.admin;

  @override
  void initState() {
    super.initState();
    unawaited(_loadContent());
    unawaited(_loadTickets());
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    _faqSearchController.dispose();
    _relatedDocumentIdController.dispose();
    _errorCodeController.dispose();
    _operationRequestIdController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : {};

  List<Map<String, dynamic>> _asMapList(Object? value) => value is List
      ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
      : [];

  Future<void> _loadContent() async {
    try {
      final cached = await PublicAppContent.readCache();
      if (cached != null && mounted) {
        setState(() {
          _contact = _asMap(cached['contact_info']);
          _faq = _asMapList(cached['faq']);
          _loadingContent = false;
        });
      }
    } catch (_) {
      // The server remains the source of truth when the local cache is invalid.
    }
    try {
      if (_contentCacheError != null && mounted) {
        setState(() => _contentCacheError = null);
      }
      final content = await PublicAppContent.refresh(
        onCacheError: (error) {
          if (mounted) setState(() => _contentCacheError = error.toString());
        },
      );
      if (!mounted) return;
      setState(() {
        _contact = _asMap(content['contact_info']);
        _faq = _asMapList(content['faq']);
        _contentError = null;
        _loadingContent = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _contentError = error.toString();
        _loadingContent = false;
      });
    }
  }

  Future<void> _loadTickets() async {
    try {
      final response = await ApiService().post({
        'action':
            _isAdmin ? 'support_ticket_admin_list' : 'support_ticket_list',
      });
      if (!mounted) return;
      setState(() {
        _tickets = _asMapList(response['tickets']);
        _ticketError = null;
        _loadingTickets = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _ticketError = error.toString();
        _loadingTickets = false;
      });
    }
  }

  Future<void> _chooseScreenshot() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1000,
        maxHeight: 1000,
        imageQuality: 55,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 30000) {
        _message('حجم الصورة بعد الضغط أكبر من 30 كيلوبايت؛ اختر صورة أصغر.');
        return;
      }
      if (!mounted) return;
      setState(() {
        _attachment = bytes;
        _attachmentName = file.name;
      });
    } catch (error) {
      if (mounted) _message('تعذر اختيار الصورة: $error', isError: true);
    }
  }

  Future<Map<String, dynamic>> _diagnostics() async {
    final result = <String, dynamic>{
      'user_id':
          widget.session['user_id'] ?? widget.session['customer_id'] ?? '',
    };
    if (_includeDiagnostics) {
      final package = await PackageInfo.fromPlatform();
      result.addAll({
        'app_version': package.version,
        'build_number': package.buildNumber,
        'device': kIsWeb
            ? 'Web'
            : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      });
    }
    if (_includeOperationContext) {
      result['operation_context'] = {
        'document_type': _relatedDocumentType,
        'document_id': _relatedDocumentIdController.text.trim(),
        'error_code': _errorCodeController.text.trim(),
        'request_id': _operationRequestIdController.text.trim(),
      };
    }
    return result;
  }

  Future<void> _submitTicket() async {
    if (_pendingTicketPayload != null) {
      await _sendPendingTicket();
      return;
    }
    final description = _descriptionController.text.trim();
    if (description.isEmpty) {
      _message('اكتب وصفًا للمشكلة قبل الإرسال.');
      return;
    }
    if (description.length > 3000) {
      _message('يجب ألا يتجاوز وصف البلاغ 3000 محرف.');
      return;
    }
    setState(() => _sending = true);
    try {
      final includeAnyDiagnostics =
          _includeDiagnostics || _includeOperationContext;
      final payload = <String, dynamic>{
        'action': 'support_ticket_create',
        'client_request_id': ClientRequestId.create(),
        'type': _ticketType,
        'description': description,
        'attach_diagnostics': includeAnyDiagnostics,
        if (includeAnyDiagnostics) 'diagnostics': await _diagnostics(),
        if (_attachment != null)
          'attachment_base64': base64Encode(_attachment!),
      };
      if (!mounted) return;
      setState(() => _pendingTicketPayload = Map.unmodifiable(payload));
      await _sendPendingTicket(alreadySending: true);
    } catch (error) {
      if (mounted) {
        _message('تعذر تجهيز البلاغ للإرسال: $error', isError: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendPendingTicket({bool alreadySending = false}) async {
    final payload = _pendingTicketPayload;
    if (payload == null || (_sending && !alreadySending)) return;
    if (!alreadySending) setState(() => _sending = true);
    try {
      final response = await ApiService().post(payload);
      if (!mounted) return;
      _descriptionController.clear();
      setState(() {
        _pendingTicketPayload = null;
        _attachment = null;
        _attachmentName = null;
        _includeDiagnostics = false;
        _includeOperationContext = false;
        _relatedDocumentIdController.clear();
        _errorCodeController.clear();
        _operationRequestIdController.clear();
      });
      _message('تم إرسال البلاغ ${response['ticket_id'] ?? ''}.');
      await _loadTickets();
    } catch (error) {
      if (mounted) {
        _message(
          'لم يتأكد تسجيل البلاغ. إعادة المحاولة سترسل البيانات نفسها: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _updateTicket(
    String ticketId,
    String status,
    String response,
    String expectedUpdatedAt,
  ) async {
    try {
      await ApiService().post({
        'action': 'support_ticket_update',
        'ticket_id': ticketId,
        'status': status,
        'response': response,
        'expected_updated_at': expectedUpdatedAt,
      });
      if (!mounted) return;
      _message('تم تحديث البلاغ.');
      await _loadTickets();
    } catch (error) {
      if (mounted) {
        _message(
          error is ApiException && error.code == 'TICKET_CONFLICT'
              ? 'تغير البلاغ على الخادم. حدّث القائمة وراجع التعارض قبل الحفظ.'
              : 'تعذر تحديث البلاغ: $error',
          isError: true,
        );
        if (error is ApiException && error.code == 'TICKET_CONFLICT') {
          await _loadTickets();
        }
      }
    }
  }

  String _ticketTypeLabel(String value) => switch (value) {
        'account' => 'الحساب',
        'order' => 'الطلبات',
        'payment' => 'المدفوعات',
        'suggestion' => 'اقتراح',
        'other' => 'أخرى',
        _ => 'مشكلة تقنية',
      };

  String _statusLabel(String value) => switch (value) {
        'in_progress' => 'قيد المعالجة',
        'resolved' => 'محلول',
        _ => 'مفتوح',
      };

  void _message(String value, {bool isError = false}) {
    AppToast.show(context, value, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    final query = _faqSearchController.text.trim().toLowerCase();
    final visibleFaq = _faq.where((item) {
      final text = '${item['question'] ?? ''} ${item['answer'] ?? ''}';
      return text.toLowerCase().contains(query);
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('الدعم'),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed: () {
              _loadContent();
              _loadTickets();
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([_loadContent(), _loadTickets()]);
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.support_agent)),
                title: const Text('اتصل بنا'),
                subtitle: Text(
                  _contact['support_hours']?.toString().trim().isNotEmpty ==
                          true
                      ? 'ساعات الدعم: ${_contact['support_hours']}'
                      : 'اختر قناة التواصل المتاحة',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ContactScreen()),
                ),
              ),
            ),
            if (_contact['expected_response_time']
                    ?.toString()
                    .trim()
                    .isNotEmpty ==
                true)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  'زمن الرد المتوقع: ${_contact['expected_response_time']}',
                ),
              ),
            if (_contentError != null)
              Text(
                _loadingContent
                    ? 'جارٍ مزامنة معلومات الدعم…'
                    : 'تعذر تحديث معلومات الدعم؛ قد تظهر بيانات محفوظة على الجهاز.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (_contentCacheError != null)
              Text(
                'تم تحديث معلومات الدعم من الخادم، لكن تعذر حفظ نسخة للاستخدام دون اتصال.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            _sectionTitle('أبلغ عن مشكلة'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: _ticketType,
                      decoration: const InputDecoration(
                        labelText: 'نوع البلاغ',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                            value: 'bug', child: Text('مشكلة تقنية')),
                        DropdownMenuItem(
                            value: 'account', child: Text('الحساب')),
                        DropdownMenuItem(
                            value: 'order', child: Text('الطلبات')),
                        DropdownMenuItem(
                            value: 'payment', child: Text('المدفوعات')),
                        DropdownMenuItem(
                            value: 'suggestion', child: Text('اقتراح ميزة')),
                        DropdownMenuItem(value: 'other', child: Text('أخرى')),
                      ],
                      onChanged: _ticketLocked
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() => _ticketType = value);
                              }
                            },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _descriptionController,
                      minLines: 3,
                      maxLines: 7,
                      maxLength: 3000,
                      enabled: !_ticketLocked,
                      decoration: const InputDecoration(
                        labelText: 'وصف المشكلة أو الاقتراح',
                        border: OutlineInputBorder(),
                        alignLabelWithHint: true,
                      ),
                    ),
                    if (_attachment != null) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(
                          _attachment!,
                          height: 150,
                          fit: BoxFit.cover,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _ticketLocked
                            ? null
                            : () => setState(() {
                                  _attachment = null;
                                  _attachmentName = null;
                                }),
                        icon: const Icon(Icons.delete_outline),
                        label: Text('إزالة ${_attachmentName ?? 'الصورة'}'),
                      ),
                    ],
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _includeDiagnostics,
                      onChanged: _ticketLocked
                          ? null
                          : (value) => setState(
                                () => _includeDiagnostics = value ?? false,
                              ),
                      title: const Text('إرفاق معلومات تشخيصية'),
                      subtitle: const Text(
                        'نسخة التطبيق ونظام الجهاز ورقم الحساب فقط؛ لا تُرفق كلمات مرور.',
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _includeOperationContext,
                      onChanged: _ticketLocked
                          ? null
                          : (value) => setState(
                                () => _includeOperationContext = value ?? false,
                              ),
                      title: const Text('إرفاق سياق عملية اختياري'),
                      subtitle: const Text(
                        'بموافقتك فقط؛ أرقام المستندات ورموز الأخطاء ومعرّف الطلب. '
                        'لا تُدخل كلمة مرور أو رمز دخول.',
                      ),
                    ),
                    if (_includeOperationContext) ...[
                      DropdownButtonFormField<String>(
                        initialValue: _relatedDocumentType,
                        decoration: const InputDecoration(
                          labelText: 'نوع المستند المرتبط',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'order',
                            child: Text('طلب'),
                          ),
                          DropdownMenuItem(
                            value: 'sales_invoice',
                            child: Text('فاتورة مبيعات'),
                          ),
                          DropdownMenuItem(
                            value: 'inventory_receipt',
                            child: Text('مستند استلام'),
                          ),
                          DropdownMenuItem(
                            value: 'product',
                            child: Text('مادة'),
                          ),
                        ],
                        onChanged: _ticketLocked
                            ? null
                            : (value) {
                                if (value != null) {
                                  setState(() => _relatedDocumentType = value);
                                }
                              },
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _relatedDocumentIdController,
                        enabled: !_ticketLocked,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          labelText: 'رقم المستند (اختياري)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      TextField(
                        controller: _errorCodeController,
                        enabled: !_ticketLocked,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          labelText: 'رمز الخطأ (اختياري)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      TextField(
                        controller: _operationRequestIdController,
                        enabled: !_ticketLocked,
                        maxLength: 100,
                        decoration: const InputDecoration(
                          labelText: 'معرّف الطلب المتعطل (اختياري)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: _ticketLocked ? null : _chooseScreenshot,
                        icon: const Icon(Icons.image_outlined),
                        label: const Text(
                            'إرفاق لقطة شاشة اختيارية (30 كيلوبايت كحد أقصى)'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _sending ? null : _submitTicket,
                        icon: _sending
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.send_outlined),
                        label: Text(
                          _pendingTicketPayload != null
                              ? 'إعادة محاولة إرسال البلاغ نفسه'
                              : 'إرسال البلاغ',
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'سيظهر رقم البلاغ وحالته هنا. لا يُضمن الرد الفوري؛ راجع ساعات الدعم أعلاه.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            _sectionTitle(_isAdmin ? 'بلاغات المستخدمين' : 'بلاغاتي'),
            if (_loadingTickets)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_ticketError != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_outlined),
                  title: const Text('تعذر تحميل البلاغات'),
                  subtitle: Text(_ticketError!),
                  trailing: IconButton(
                    onPressed: _loadTickets,
                    icon: const Icon(Icons.refresh),
                  ),
                ),
              )
            else if (_tickets.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('لا توجد بلاغات بعد.'),
                ),
              )
            else
              for (final ticket in _tickets)
                _isAdmin
                    ? _AdminTicketCard(
                        key: ValueKey(ticket['ticket_id']),
                        ticket: ticket,
                        onSave: _updateTicket,
                      )
                    : _userTicketCard(ticket),
            _sectionTitle('الأسئلة الشائعة'),
            TextField(
              controller: _faqSearchController,
              decoration: InputDecoration(
                labelText: 'ابحث في الأسئلة',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  onPressed: () {
                    _faqSearchController.clear();
                    setState(() {});
                  },
                  icon: const Icon(Icons.clear),
                ),
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            if (_faq.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _contentError != null
                        ? 'الأسئلة الشائعة غير متاحة دون اتصال.'
                        : 'ستظهر الأسئلة الشائعة هنا عند إضافتها من إعدادات التطبيق.',
                  ),
                ),
              )
            else if (visibleFaq.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('لا توجد نتائج مطابقة.'),
              )
            else
              for (final item in visibleFaq)
                Card(
                  child: ExpansionTile(
                    title: Text(item['question']?.toString() ?? ''),
                    childrenPadding:
                        const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(item['answer']?.toString() ?? ''),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(4, 18, 4, 8),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      );

  Widget _userTicketCard(Map<String, dynamic> ticket) {
    final status = ticket['status']?.toString() ?? 'open';
    final response = ticket['response']?.toString().trim() ?? '';
    return Card(
      child: ExpansionTile(
        leading: Icon(
          status == 'resolved'
              ? Icons.check_circle_outline
              : status == 'in_progress'
                  ? Icons.pending_outlined
                  : Icons.mark_email_unread_outlined,
        ),
        title:
            Text('${ticket['ticket_id'] ?? 'بلاغ'} · ${_statusLabel(status)}'),
        subtitle: Text(_ticketTypeLabel(ticket['type']?.toString() ?? '')),
        childrenPadding: const EdgeInsets.all(16),
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(ticket['description']?.toString() ?? ''),
          ),
          if (response.isNotEmpty) ...[
            const Divider(),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text('رد الدعم: $response'),
            ),
          ],
        ],
      ),
    );
  }
}

class _AdminTicketCard extends StatefulWidget {
  const _AdminTicketCard({
    super.key,
    required this.ticket,
    required this.onSave,
  });

  final Map<String, dynamic> ticket;
  final Future<void> Function(
    String id,
    String status,
    String response,
    String expectedUpdatedAt,
  ) onSave;

  @override
  State<_AdminTicketCard> createState() => _AdminTicketCardState();
}

class _AdminTicketCardState extends State<_AdminTicketCard> {
  late final TextEditingController _responseController;
  late String _status;
  late String _baselineStatus;
  late String _baselineResponse;
  late String _expectedUpdatedAt;
  Uint8List? _attachmentBytes;
  bool _invalidAttachmentEncoding = false;
  bool _attachmentLoaded = false;
  bool _loadingAttachment = false;
  bool _attachmentFailed = false;
  bool _responseConflict = false;
  bool _statusConflict = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _status = widget.ticket['status']?.toString() ?? 'open';
    _baselineStatus = _status;
    _baselineResponse = widget.ticket['response']?.toString() ?? '';
    _expectedUpdatedAt = widget.ticket['updated_at']?.toString() ?? '';
    _responseController = TextEditingController(text: _baselineResponse);
  }

  @override
  void didUpdateWidget(covariant _AdminTicketCard oldWidget) {
    super.didUpdateWidget(oldWidget);

    final newStatus = widget.ticket['status']?.toString() ?? 'open';
    final newResponse = widget.ticket['response']?.toString() ?? '';
    final newUpdatedAt = widget.ticket['updated_at']?.toString() ?? '';
    if (newUpdatedAt != _expectedUpdatedAt ||
        newStatus != _baselineStatus ||
        newResponse != _baselineResponse) {
      final statusDirty = _status != _baselineStatus;
      final responseDirty = _responseController.text != _baselineResponse;
      if (statusDirty) {
        _statusConflict = _status != newStatus;
      } else {
        _status = newStatus;
      }
      if (responseDirty) {
        _responseConflict = _responseController.text != newResponse;
      } else {
        _responseController.text = newResponse;
      }
      _baselineStatus = newStatus;
      _baselineResponse = newResponse;
      _expectedUpdatedAt = newUpdatedAt;
    }
  }

  void _decodeAttachment(String encoded) {
    final trimmed = encoded.trim();
    _invalidAttachmentEncoding = false;
    _attachmentBytes = null;
    if (trimmed.isEmpty) return;
    if (trimmed.length > 40000) {
      _invalidAttachmentEncoding = true;
      return;
    }
    try {
      _attachmentBytes = base64Decode(trimmed);
    } on FormatException {
      _invalidAttachmentEncoding = true;
    }
  }

  Future<void> _loadAttachment() async {
    if (_loadingAttachment || _attachmentLoaded) return;
    setState(() {
      _loadingAttachment = true;
      _attachmentFailed = false;
    });
    try {
      final response = await ApiService().post({
        'action': 'support_ticket_attachment',
        'ticket_id': widget.ticket['ticket_id']?.toString() ?? '',
      });
      if (!mounted) return;
      setState(() {
        _decodeAttachment(response['attachment_base64']?.toString() ?? '');
        _attachmentLoaded = true;
        _loadingAttachment = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingAttachment = false;
        _attachmentFailed = true;
      });
    }
  }

  void _useLatestTicketValues() {
    setState(() {
      _status = _baselineStatus;
      _responseController.text = _baselineResponse;
      _statusConflict = false;
      _responseConflict = false;
    });
  }

  void _keepDraftAgainstLatestValues() {
    setState(() {
      _statusConflict = false;
      _responseConflict = false;
    });
  }

  @override
  void dispose() {
    _responseController.dispose();
    super.dispose();
  }

  String _statusLabel(String status) => switch (status) {
        'in_progress' => 'قيد المعالجة',
        'resolved' => 'محلول',
        _ => 'مفتوح',
      };

  @override
  Widget build(BuildContext context) {
    final ticketId = widget.ticket['ticket_id']?.toString() ?? '';
    final hasAttachment = widget.ticket['has_attachment'] == true;
    final diagnostics = widget.ticket['diagnostics_json']?.toString() ?? '';
    final conflicts = _responseConflict || _statusConflict;
    return Card(
      child: ExpansionTile(
        title: Text('$ticketId · ${_statusLabel(_status)}'),
        subtitle: Text(
          '${widget.ticket['username'] ?? 'حساب'} · ${widget.ticket['type'] ?? ''}',
        ),
        onExpansionChanged: (expanded) {
          if (expanded && hasAttachment) _loadAttachment();
        },
        childrenPadding: const EdgeInsets.all(16),
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(widget.ticket['description']?.toString() ?? ''),
          ),
          if (diagnostics.isNotEmpty) ...[
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text('معلومات التشخيص',
                  style: Theme.of(context).textTheme.titleSmall),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SelectableText(() {
                try {
                  final decoded = jsonDecode(diagnostics);
                  return const JsonEncoder.withIndent('  ').convert(decoded);
                } on FormatException {
                  return 'تعذر قراءة معلومات التشخيص المرفقة.';
                }
              }()),
            ),
          ],
          if (hasAttachment && !_attachmentLoaded)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: _loadingAttachment
                  ? const Center(child: CircularProgressIndicator())
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _loadAttachment,
                        icon: const Icon(Icons.attach_file),
                        label: Text(_attachmentFailed
                            ? 'تعذر تحميل المرفق؛ إعادة المحاولة'
                            : 'عرض المرفق'),
                      ),
                    ),
            ),
          if (_attachmentBytes != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Image.memory(
                _attachmentBytes!,
                height: 180,
                errorBuilder: (_, __, ___) => const Text(
                    'ترميز المرفق صالح، لكن البيانات لا تمثل صورة قابلة للعرض.'),
              ),
            ),
          if (_invalidAttachmentEncoding)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('ترميز المرفق غير صالح أو يتجاوز الحجم المسموح.'),
            ),
          if (conflicts) ...[
            const SizedBox(height: 8),
            Text(
              'تغيرت حالة البلاغ أو رده على الخادم أثناء تحرير هذه البطاقة. '
              'لن تُرسل التعديلات حتى تراجع القيم الأحدث.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            Text('الحالة الحالية على الخادم: ${_statusLabel(_baselineStatus)}'),
            if (_responseConflict)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text('الرد الحالي على الخادم: $_baselineResponse'),
              ),
            TextButton(
              onPressed: _saving ? null : _useLatestTicketValues,
              child: const Text('استخدام أحدث بيانات الخادم'),
            ),
            TextButton(
              onPressed: _saving ? null : _keepDraftAgainstLatestValues,
              child: const Text('الاحتفاظ بتعديلاتي بعد مراجعة الخادم'),
            ),
          ],
          TextField(
            controller: _responseController,
            enabled: !_saving,
            maxLength: 2000,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'رد للمستخدم',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(_status),
            initialValue:
                const {'open', 'in_progress', 'resolved'}.contains(_status)
                    ? _status
                    : 'open',
            decoration: const InputDecoration(
              labelText: 'حالة البلاغ',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'open', child: Text('مفتوح')),
              DropdownMenuItem(
                  value: 'in_progress', child: Text('قيد المعالجة')),
              DropdownMenuItem(value: 'resolved', child: Text('محلول')),
            ],
            onChanged: _saving
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _status = value);
                    }
                  },
          ),
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              onPressed: _saving || conflicts || _expectedUpdatedAt.isEmpty
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      await widget.onSave(
                        ticketId,
                        _status,
                        _responseController.text.trim(),
                        _expectedUpdatedAt,
                      );
                      if (mounted) setState(() => _saving = false);
                    },
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('حفظ التحديث'),
            ),
          ),
        ],
      ),
    );
  }
}
