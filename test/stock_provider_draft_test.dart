import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/models/stock_models.dart';
import 'package:orca_order/providers/stock_provider.dart';
import 'package:orca_order/services/api_service.dart';

String _draftKey(String scope) =>
    'stock_draft_v1_${sha256.convert(utf8.encode(scope))}';
String _pendingBatchKey(String scope) =>
    'stock_pending_batch_v1_${sha256.convert(utf8.encode(scope))}';

Map<String, dynamic> _savedDraft(String owner) => {
      'owner': owner,
      'lines': [
        {
          'code': 'ITEM-1',
          'name': 'Item 1',
          'operation': 'add',
          'quantity': 3,
          'reason': 'Restock',
          'base_quantity': 5,
          'expected_version': 2,
        },
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('restores a draft only for its storage scope', () async {
    const accountAScope = 'production|server|account-a|manager|warehouse-1';
    const accountBScope = 'production|server|account-b|manager|warehouse-1';
    SharedPreferences.setMockInitialValues({
      _draftKey(accountAScope): jsonEncode(_savedDraft(accountAScope)),
    });

    final providerA = StockProvider(storageScope: accountAScope);
    await providerA.restoreDraft();
    expect(providerA.draftCount, 1);
    expect(providerA.restoredDraft, isTrue);

    final providerB = StockProvider(storageScope: accountBScope);
    await providerB.restoreDraft();
    expect(providerB.draftCount, 0);
    expect(providerB.restoredDraft, isFalse);

    providerA.dispose();
    providerB.dispose();
  });

  test('rejects a draft whose stored owner does not match its scope', () async {
    const scope = 'production|server|account-b|manager|warehouse-1';
    SharedPreferences.setMockInitialValues({
      _draftKey(scope): jsonEncode(_savedDraft('account-a')),
    });

    final provider = StockProvider(storageScope: scope);
    await provider.restoreDraft();

    expect(provider.draftCount, 0);
    expect(provider.restoredDraft, isFalse);
    provider.dispose();
  });

  test('reports and skips invalid persisted draft lines', () async {
    const scope = 'production|server|account-a|manager|warehouse-1';
    final draft = _savedDraft(scope);
    draft['lines'] = [
      ...draft['lines'] as List,
      {
        'code': 'ITEM-2',
        'name': 'Item 2',
        'operation': 'unknown',
        'quantity': 0,
        'reason': 'Restock',
        'base_quantity': 5,
        'expected_version': 2,
      },
    ];
    SharedPreferences.setMockInitialValues({
      _draftKey(scope): jsonEncode(draft),
    });

    final provider = StockProvider(storageScope: scope);
    await provider.restoreDraft();
    expect(provider.draftCount, 1);
    expect(provider.draftRestoreIssues, hasLength(1));
    expect(provider.draftRestoreIssues.single, contains('ITEM-2'));
    provider.dispose();
  });

  test('stock draft parsing rejects unknown operations and non-finite amounts',
      () {
    final valid =
        (_savedDraft('owner')['lines'] as List).single as Map<String, dynamic>;
    expect(
      () => StockDraftLine.fromJson({...valid, 'operation': 'mystery'}),
      throwsFormatException,
    );
    expect(
      () => StockDraftLine.fromJson({...valid, 'quantity': double.infinity}),
      throwsFormatException,
    );
  });

  test('migrates a legacy pending request before retrying it', () async {
    const scope = 'production|server|account-a|manager|warehouse-1';
    final legacy = _savedDraft(scope)
      ..['request_id'] = 'legacy-request'
      ..['pending_batch'] = {
        'items': [
          {
            'code': 'ITEM-1',
            'operation': 'add',
            'quantity': 3,
            'expected_version': 2,
            'reason': 'Restock',
          },
        ],
        'note': 'Legacy note',
        'allow_negative': false,
      };
    SharedPreferences.setMockInitialValues({
      _draftKey(scope): jsonEncode(legacy),
    });

    final calls = <String>[];
    final provider = StockProvider(
      storageScope: scope,
      batchSubmitter: ({
        required requestId,
        required items,
        required note,
        required allowNegative,
      }) async {
        calls.add('$requestId|$note|$allowNegative|${items.length}');
        return {'success': false, 'status': 'rejected'};
      },
    );
    await provider.restoreDraft();
    expect(provider.hasPendingBatch, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_pendingBatchKey(scope)), isNotNull);

    await provider.submitDraft(note: 'Changed note', allowNegative: true);
    expect(calls, ['legacy-request|Legacy note|false|1']);
    provider.dispose();
  });

  test('locks the submitted snapshot and retries with the same payload',
      () async {
    const scope = 'production|server|account-a|manager|warehouse-1';
    final firstResponse = Completer<Map<String, dynamic>>();
    final secondResponse = Completer<Map<String, dynamic>>();
    final firstCall = Completer<void>();
    var callCount = 0;
    final calls = <({
      String requestId,
      List<Map<String, dynamic>> items,
      String note,
      bool allowNegative,
    })>[];
    Future<Map<String, dynamic>> submitter({
      required String requestId,
      required List<Map<String, dynamic>> items,
      required String note,
      required bool allowNegative,
    }) {
      calls.add((
        requestId: requestId,
        items: items,
        note: note,
        allowNegative: allowNegative,
      ));
      callCount++;
      if (callCount == 1) {
        firstCall.complete();
        return firstResponse.future;
      }
      return secondResponse.future;
    }

    var provider = StockProvider(
      storageScope: scope,
      batchSubmitter: submitter,
    );
    final item = StockItem(
      product: Product(
        code: 'ITEM-1',
        name: 'Item 1',
        category: '',
        origin: '',
        unit: 'piece',
        price: 1,
        quantity: 5,
        version: 3,
      ),
      status: StockStatus.ok,
    );
    provider.setLine(
      item,
      operation: StockOperation.add,
      quantity: 2,
      reason: 'Restock',
    );

    final firstAttempt = provider.submitDraft(
      note: 'Original batch',
      allowNegative: false,
    );
    await firstCall.future;

    provider.setLine(
      item,
      operation: StockOperation.set,
      quantity: 9,
      reason: 'Changed during submit',
    );
    provider.removeLine('ITEM-1');
    provider.clearDraft();
    expect(provider.draftCount, 1);
    expect(provider.lineFor('ITEM-1')?.quantity, 2);

    final preferences = await SharedPreferences.getInstance();
    final persisted = jsonDecode(preferences.getString(_draftKey(scope))!);
    expect(persisted.containsKey('request_id'), isFalse);
    final pending = jsonDecode(preferences.getString(_pendingBatchKey(scope))!);
    expect(pending['request_id'], calls.single.requestId);
    expect(pending['note'], 'Original batch');
    expect(pending['allow_negative'], isFalse);
    expect(pending['fingerprint'], isNotEmpty);

    firstResponse.completeError(
      const ApiException(
        code: 'TIMEOUT',
        message: 'Timed out',
        retryable: true,
        transportFailure: true,
      ),
    );
    await expectLater(firstAttempt, throwsA(isA<ApiException>()));
    provider.setLine(
      item,
      operation: StockOperation.set,
      quantity: 42,
      reason: 'Different batch',
    );
    expect(provider.lineFor('ITEM-1')?.quantity, 2);

    provider.dispose();
    provider = StockProvider(
      storageScope: scope,
      batchSubmitter: submitter,
    );
    await provider.restoreDraft();
    expect(provider.restoredDraft, isTrue);
    final retry = provider.submitDraft(
      note: 'Changed retry note',
      allowNegative: true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls, hasLength(2));
    expect(calls[1].requestId, calls[0].requestId);
    expect(calls[1].items, calls[0].items);
    expect(calls[1].note, 'Original batch');
    expect(calls[1].allowNegative, isFalse);
    secondResponse.complete({
      'success': true,
      'status': 'applied',
      'applied': <dynamic>[],
    });
    await retry;

    expect(provider.draftCount, 0);
    provider.dispose();
  });
}
