import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/entity_ids.dart';
import '../utils/permissions.dart';
import 'security_sessions_screen.dart';

class UserManagementScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  final Future<Map<String, dynamic>> Function()? usersLoader;
  const UserManagementScreen({
    super.key,
    required this.session,
    this.usersLoader,
  });

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  static const _roles = <String>[
    'customer',
    'salesperson',
    'warehouse',
    'accountant',
    'manager',
    'admin',
  ];
  static const _nonAdminManagedRoles = <String>[
    'customer',
    'salesperson',
    'warehouse',
  ];
  static const _customerTypes = <String>[
    'زبون جملة',
    'زبون نصف جملة',
    'زبون مفرق',
    'زبون موزع',
  ];

  List<Map<String, dynamic>> _users = [];
  bool _isLoading = true;
  String? _error;
  int _loadGeneration = 0;
  final Set<String> _busyResetIds = {};
  String _filterRole = 'all';
  String _filterStatus = 'all';
  String _filterCustomerType = 'all';
  String _filterCity = 'all';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _fetchUsers();
  }

  Future<void> _fetchUsers() async {
    final generation = ++_loadGeneration;
    final requestToken = ApiService().token;
    final requestUser = ApiService().currentUser?['user_id'] ??
        ApiService().currentUser?['username'];
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final response = await (widget.usersLoader?.call() ??
          ApiService().post({'action': 'users_list'}));
      final rows = response['users'];
      if (rows is! List) throw StateError('استجابة قائمة الحسابات غير صالحة');
      if (!mounted ||
          generation != _loadGeneration ||
          requestToken != ApiService().token ||
          requestUser !=
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        return;
      }
      
      final users = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      
      // التحقق من صحة الفلاتر بعد التحديث
      final cities = users
          .map((u) => u['city']?.toString() ?? '')
          .where((c) => c.isNotEmpty)
          .toSet();
      
      setState(() {
        _users = users;
        _isLoading = false;
        if (_filterCity != 'all' && !cities.contains(_filterCity)) {
          _filterCity = 'all';
        }
      });
    } catch (error) {
      if (mounted &&
          generation == _loadGeneration &&
          requestToken == ApiService().token &&
          requestUser ==
              (ApiService().currentUser?['user_id'] ??
                  ApiService().currentUser?['username'])) {
        setState(() {
          _error = error.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showUserDialog([Map<String, dynamic>? user]) async {
    final name = TextEditingController(text: user?['full_name']?.toString());
    final username = TextEditingController(text: user?['username']?.toString());
    final phone = TextEditingController(text: user?['phone']?.toString());
    final city = TextEditingController(text: user?['city']?.toString());
    final address = TextEditingController(text: user?['address']?.toString());
    final email = TextEditingController(text: user?['email']?.toString());
    final notes =
        TextEditingController(text: user?['internal_notes']?.toString());
    final cashBox =
        TextEditingController(text: user?['cash_box_id']?.toString());
    var role = user == null ? 'customer' : _normalizedRole(user['role']);

    var customerType = user?['customer_type']?.toString() ?? '';
    var active = user?['status'] == 'active';
    final isAdmin = widget.session['role']?.toString().toLowerCase() == 'admin';
    final availableRoles = isAdmin
        ? _roles
        : _roles
            .where((value) => _nonAdminManagedRoles.contains(value))
            .toList();

    // التأكد من وجود الدور الحالي في القائمة لتجنب خطأ حقل الاختيار
    final List<String> roleOptions = List.from(availableRoles);
    if (!roleOptions.contains(role)) {
      roleOptions.add(role);
    }
    
    if (user != null && !availableRoles.contains(role) && !isAdmin) {
      AppToast.show(context, 'لا تملك صلاحية تعديل هذا الحساب ذو الامتياز العالي',
          isError: true);
      return;
    }
    var canViewWholesalePrice = user?['can_view_wholesale_price'] == true ||
        user?['can_view_wholesale_price'] == 1 ||
        user?['can_view_wholesale_price'] == '1' ||
        user?['can_view_wholesale_price'] == 'true';
    final canManageWholesalePrice = isAdmin;
    var clientRequestId = user == null ? ClientRequestId.create() : null;
    Map<String, dynamic>? pendingCreateRequest;
    var createOutcomeUncertain = false;
    var createRequestLocked = false;
    var saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: !createRequestLocked,
          child: AlertDialog(
            title: Text(user == null ? 'إضافة حساب' : 'تعديل الحساب'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: AbsorbPointer(
                  absorbing: createRequestLocked,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (createOutcomeUncertain)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text(
                            'نتيجة الإنشاء غير مؤكدة. ستعيد المحاولة إرسال الطلب '
                            'نفسه دون تغيير.',
                          ),
                        ),
                      TextField(
                        controller: username,
                        textDirection: TextDirection.ltr,
                        decoration:
                            const InputDecoration(labelText: 'اسم الدخول'),
                      ),
                      TextField(
                        controller: name,
                        decoration:
                            const InputDecoration(labelText: 'الاسم الكامل'),
                      ),
                      TextField(
                        controller: phone,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(labelText: 'الهاتف'),
                      ),
                      TextField(
                        controller: city,
                        decoration: const InputDecoration(labelText: 'المدينة'),
                      ),
                      TextField(
                        controller: address,
                        decoration: const InputDecoration(
                            labelText: 'العنوان (اختياري)'),
                      ),
                      TextField(
                        controller: email,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                            labelText: 'البريد الإلكتروني (اختياري)'),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: role,
                        decoration: const InputDecoration(labelText: 'الدور'),
                        items: roleOptions
                            .map((value) => DropdownMenuItem(
                                  value: value,
                                  child: Text(_roleName(value)),
                                ))
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => role = value);
                          }
                        },
                      ),
                      if (role == 'customer')
                        DropdownButtonFormField<String>(
                          initialValue: _customerTypes.contains(customerType)
                              ? customerType
                              : null,
                          decoration:
                              const InputDecoration(labelText: 'نوع الزبون *'),
                          items: _customerTypes
                              .map((value) => DropdownMenuItem(
                                    value: value,
                                    child: Text(value),
                                  ))
                              .toList(),
                          onChanged: (value) {
                            if (value != null) {
                              setDialogState(() => customerType = value);
                            }
                          },
                        ),
                      if (role == 'salesperson')
                        TextField(
                          controller: cashBox,
                          decoration: const InputDecoration(
                            labelText: 'معرف صندوق التحصيل',
                            helperText:
                                'تُخصم مبيعات المندوب من المخزون العام الموحد.',
                          ),
                        ),
                      TextField(
                        controller: notes,
                        maxLines: 2,
                        decoration:
                            const InputDecoration(labelText: 'ملاحظات داخلية'),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('الحساب مفعل'),
                        value: active,
                        onChanged: (value) =>
                            setDialogState(() => active = value),
                      ),
                      if (user == null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            active
                                ? 'سيُنشأ الحساب مفعّلًا.'
                                : 'سيُنشأ الحساب غير مفعّل حتى تفعيل هذا الخيار.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      if (canManageWholesalePrice)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('السماح برؤية سعر الجملة'),
                          subtitle: const Text(
                            'يظهر سعر الجملة في بطاقة المنتج لهذا الحساب.',
                          ),
                          value: canViewWholesalePrice,
                          onChanged: (value) => setDialogState(
                            () => canViewWholesalePrice = value,
                          ),
                        ),
                      if (user == null)
                        const Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            'تُولَّد كلمة مرور مؤقتة عشوائية تظهر مرة واحدة بعد الحفظ، ويجب تغييرها عند أول دخول',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving || createRequestLocked
                    ? null
                    : () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: saving || createRequestLocked
                    ? null
                    : () async {
                        if (name.text.trim().isEmpty ||
                            username.text.trim().isEmpty ||
                            (role == 'customer' &&
                                !_customerTypes.contains(customerType))) {
                          AppToast.show(
                            context,
                            'أكمل الاسم واسم الدخول ونوع الزبون',
                          );
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          final request = pendingCreateRequest ??
                              <String, dynamic>{
                                'action': user == null
                                    ? 'user_create'
                                    : 'user_update_admin',
                                if (user == null)
                                  'client_request_id': clientRequestId,
                                if (user != null) 'user_id': user['user_id'],
                                'username': username.text.trim(),
                                'full_name': name.text.trim(),
                                'phone': phone.text.trim(),
                                'city': city.text.trim(),
                                'address': address.text.trim(),
                                'email': email.text.trim(),
                                'internal_notes': notes.text.trim(),
                                'role': role,
                                'customer_type':
                                    role == 'customer' ? customerType : '',
                                'status': active ? 'active' : 'inactive',
                                if (canManageWholesalePrice)
                                  'can_view_wholesale_price':
                                      canViewWholesalePrice,
                                if (role == 'salesperson')
                                  'cash_box_id': cashBox.text.trim(),
                              };
                          if (user == null) {
                            pendingCreateRequest = request;
                            setDialogState(() => createRequestLocked = true);
                          }
                          final response = await ApiService().post(request);
                          if (!mounted) return;
                          final temporaryPassword =
                              response['temporary_password']?.toString();
                          final createdAccount = response['user'];
                          final createdUsername = (createdAccount is Map
                                  ? createdAccount['username']?.toString()
                                  : null) ??
                              username.text.trim();
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                          await _fetchUsers();
                          if (!mounted) return;
                          if (temporaryPassword == null ||
                              temporaryPassword.isEmpty) {
                            AppToast.show(
                              this.context,
                              'تم حفظ الحساب. الحساب موجود مسبقاً، وكلمة المرور المؤقتة لا تُعرض مرة أخرى؛ أعد تعيينها من قائمة الحسابات',
                            );
                          } else {
                            AppToast.show(this.context, 'تم حفظ الحساب');
                            await _showOneTimeCredentials(
                              createdUsername,
                              temporaryPassword,
                            );
                          }
                        } catch (error) {
                          if (dialogContext.mounted) {
                            final retryable = error is! ApiException ||
                                error.retryable ||
                                error.transportFailure;
                            setDialogState(() {
                              saving = false;
                              if (user == null && !retryable) {
                                pendingCreateRequest = null;
                                createOutcomeUncertain = false;
                                createRequestLocked = false;
                                clientRequestId = ClientRequestId.create();
                              } else if (user == null) {
                                createOutcomeUncertain = true;
                              }
                            });
                          }
                          if (!mounted) return;
                          AppToast.show(
                            this.context,
                            'تعذر الحفظ: $error',
                            isError: true,
                          );
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        createOutcomeUncertain
                            ? 'إعادة المحاولة بنفس البيانات'
                            : 'حفظ',
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    name.dispose();
    username.dispose();
    phone.dispose();
    city.dispose();
    address.dispose();
    email.dispose();
    notes.dispose();
    cashBox.dispose();
  }

  Future<void> _showOneTimeCredentials(
    String username,
    String password,
  ) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('بيانات الدخول المؤقتة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'تظهر كلمة المرور مرة واحدة فقط. انسخها وأرسلها لصاحب الحساب، '
              'وسيُطلب منه تغييرها عند أول دخول.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            _credentialRow('اسم المستخدم', username),
            _credentialRow('كلمة المرور', password),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(
              text: 'اسم المستخدم: $username\nكلمة المرور: $password',
            )),
            icon: const Icon(Icons.copy_all),
            label: const Text('نسخ المعلومات'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('تم'),
          ),
        ],
      ),
    );
  }

  Widget _credentialRow(String label, String value) {
    return Row(
      children: [
        Expanded(
          child: SelectableText('$label: $value'),
        ),
        IconButton(
          tooltip: 'نسخ $label',
          icon: const Icon(Icons.copy, size: 18),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: value));
            AppToast.show(context, 'تم نسخ $label');
          },
        ),
      ],
    );
  }

  Future<void> _resetPassword(Map<String, dynamic> user) async {
    final userId = user['user_id'].toString();
    if (_busyResetIds.contains(userId)) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إعادة تعيين كلمة المرور'),
        content: Text(
          'ستُولَّد كلمة مرور مؤقتة جديدة لـ ${user['full_name']} '
          'وتظهر مرة واحدة فقط، وسيُطلب منه تغييرها عند الدخول التالي '
          'وتُبطل جلساته الحالية.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    
    setState(() => _busyResetIds.add(userId));
    try {
      final response = await ApiService().post({
        'action': 'user_reset_password',
        'user_id': userId,
      });
      if (mounted) {
        final temporaryPassword =
            response['temporary_password']?.toString() ?? '';
        AppToast.show(
          context,
          'تمت إعادة التعيين وإبطال الجلسات',
        );
        await _fetchUsers();
        if (mounted && temporaryPassword.isNotEmpty) {
          await _showOneTimeCredentials(
            user['username']?.toString() ?? '',
            temporaryPassword,
          );
        }
      }
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذرت إعادة التعيين: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busyResetIds.remove(userId));
    }
  }

  String _roleName(String role) => switch (role) {
        'admin' => 'مدير عام',
        'manager' => 'مدير',
        'accountant' => 'محاسب',
        'warehouse' => 'مدير مستودع',
        'salesperson' => 'مندوب مبيعات',
        'customer' => 'زبون',
        '' => 'دور غير معروف',
        _ => 'دور غير معروف ($role)',
      };

  String _normalizedRole(Object? value) {
    final raw = value?.toString().trim() ?? '';
    final role = PermissionHelper.fromString(raw);
    return role == AppRole.user ? raw : role.name;
  }

  @override
  Widget build(BuildContext context) {
    final normalizedQuery = _query.trim().toLowerCase();
    final filteredUsers = _users.where((user) {
      final matchesRole =
          _filterRole == 'all' || _normalizedRole(user['role']) == _filterRole;
      final matchesStatus =
          _filterStatus == 'all' || user['status'] == _filterStatus;
      final matchesCustomerType = _filterCustomerType == 'all' ||
          user['customer_type'] == _filterCustomerType;
      final matchesCity = _filterCity == 'all' || user['city'] == _filterCity;
      final matchesQuery = normalizedQuery.isEmpty ||
          [
            user['full_name'],
            user['username'],
            user['phone'],
            user['city'],
            user['customer_type'],
          ].join(' ').toLowerCase().contains(normalizedQuery);
      return matchesRole &&
          matchesStatus &&
          matchesCustomerType &&
          matchesCity &&
          matchesQuery;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة الحسابات'),
        actions: [
          if (widget.session['role']?.toString().toLowerCase() == 'admin')
            IconButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const SecuritySessionsScreen(),
                ),
              ),
              tooltip: 'الجلسات والأمان',
              icon: const Icon(Icons.security),
            ),
          IconButton(
            onPressed: _fetchUsers,
            tooltip: 'تحديث',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showUserDialog(),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('إضافة حساب'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('تعذر تحميل الحسابات: $_error'),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _fetchUsers,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          TextField(
                            onChanged: (value) =>
                                setState(() => _query = value),
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              hintText:
                                  'بحث بالاسم أو الدخول أو الهاتف أو المدينة',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _filterRole,
                            decoration: const InputDecoration(
                              labelText: 'تصفية الدور',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: 'all',
                                child: Text('كل الأدوار'),
                              ),
                              ..._roles.map((value) => DropdownMenuItem(
                                    value: value,
                                    child: Text(_roleName(value)),
                                  )),
                            ],
                            onChanged: (value) => setState(
                              () => _filterRole = value ?? 'all',
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _filterStatus,
                            decoration: const InputDecoration(
                                labelText: 'تصفية الحالة'),
                            items: const [
                              DropdownMenuItem(
                                value: 'all',
                                child: Text('كل الحالات'),
                              ),
                              DropdownMenuItem(
                                value: 'active',
                                child: Text('مفعل'),
                              ),
                              DropdownMenuItem(
                                value: 'inactive',
                                child: Text('غير مفعل'),
                              ),
                            ],
                            onChanged: (value) => setState(
                              () => _filterStatus = value ?? 'all',
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _filterCustomerType,
                            decoration: const InputDecoration(
                              labelText: 'تصفية نوع الزبون',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: 'all',
                                child: Text('كل الأنواع'),
                              ),
                              ..._customerTypes.map(
                                (value) => DropdownMenuItem(
                                  value: value,
                                  child: Text(value),
                                ),
                              ),
                            ],
                            onChanged: (value) => setState(
                              () => _filterCustomerType = value ?? 'all',
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _filterCity,
                            decoration: const InputDecoration(
                                labelText: 'تصفية المدينة'),
                            items: [
                              const DropdownMenuItem(
                                value: 'all',
                                child: Text('كل المدن'),
                              ),
                              ..._users
                                  .map((user) => user['city']?.toString() ?? '')
                                  .where((city) => city.isNotEmpty)
                                  .toSet()
                                  .toList()
                                  .map((city) => DropdownMenuItem(
                                        value: city,
                                        child: Text(city),
                                      )),
                            ],
                            onChanged: (value) =>
                                setState(() => _filterCity = value ?? 'all'),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filteredUsers.isEmpty
                          ? const Center(child: Text('لا توجد حسابات مطابقة'))
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 88),
                              itemCount: filteredUsers.length,
                              itemBuilder: (context, index) {
                                final user = filteredUsers[index];
                                final active = user['status'] == 'active';
                                final theme = Theme.of(context);
                                return Card(
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  child: ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: active
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme
                                              .surfaceContainerHighest,
                                      child: Icon(
                                        Icons.person,
                                        color: active
                                            ? theme.colorScheme.onPrimary
                                            : theme
                                                .colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    title: Text(
                                      user['full_name']?.toString() ?? '',
                                    ),
                                    subtitle: Text(
                                      '${user['username']} · '
                                      '${_roleName(_normalizedRole(user['role']))}'
                                      '${user['customer_type'] == null || user['customer_type'] == '' ? '' : ' · ${user['customer_type']}'}'
                                      '${user['city'] == null || user['city'] == '' ? '' : ' · ${user['city']}'}',
                                    ),
                                    trailing: Wrap(
                                      spacing: 0,
                                      children: [
                                        IconButton(
                                          tooltip: 'تعديل',
                                          onPressed: _canEditUser(user)
                                              ? () => _showUserDialog(user)
                                              : null,
                                          icon: const Icon(Icons.edit_outlined),
                                        ),
                                        IconButton(
                                          tooltip: 'إعادة تعيين كلمة المرور',
                                          onPressed: _busyResetIds.contains(
                                                  user['user_id'].toString())
                                              ? null
                                              : () => _resetPassword(user),
                                          icon: _busyResetIds.contains(
                                                  user['user_id'].toString())
                                              ? const SizedBox(
                                                  width: 20,
                                                  height: 20,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                )
                                              : const Icon(Icons.lock_reset),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
    );
  }

  bool _canEditUser(Map<String, dynamic> user) {
    final isAdmin = widget.session['role']?.toString().toLowerCase() == 'admin';
    final role = _normalizedRole(user['role']);
    return isAdmin ||
        (_roles.contains(role) && role != 'admin' && role != 'manager');
  }
}
