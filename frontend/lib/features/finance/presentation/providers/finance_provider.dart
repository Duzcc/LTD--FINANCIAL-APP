import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:finance_app/core/network/api_client.dart';
import 'package:finance_app/core/utils/dates.dart';
import 'package:finance_app/core/validation/validators.dart';
import 'package:finance_app/features/auth/data/datasources/auth_remote_data_source.dart';
import 'package:finance_app/features/auth/data/datasources/session_store.dart';
import 'package:finance_app/features/auth/data/datasources/session_client.dart';
import 'package:finance_app/features/auth/domain/entities/account_session.dart';
import 'package:finance_app/features/finance/data/datasources/finance_local_data_source.dart';
import 'package:finance_app/features/finance/data/datasources/sync_remote_data_source.dart';
import 'package:finance_app/features/finance/data/models/account_snapshot.dart';
import 'package:finance_app/features/finance/data/sync/change_tracker.dart';
import 'package:finance_app/features/finance/domain/entities/entities.dart';
import 'package:finance_app/features/finance/domain/finance_store.dart';
import 'package:finance_app/features/finance/domain/ledger_queries.dart';
import 'package:finance_app/features/finance/domain/ledger_rules.dart';

export 'package:finance_app/features/auth/domain/entities/account_session.dart';
export 'package:finance_app/features/finance/domain/ledger_queries.dart' show DebtTotals;

class FinanceProvider extends ChangeNotifier with LedgerQueries, LedgerRules implements FinanceStore {
  FinanceProvider({SharedPreferences? storage, ApiClient? api, SessionStore? sessionStore})
      : _local = FinanceLocalDataSource(storage),
        _sessionStore = sessionStore ?? SecureSessionStore(),
        api = api ?? ApiClient() {
    _client = SessionClient(this.api,
        session: () => session,
        serverUrl: () => serverUrl,
        onRefreshed: (next) async {
          session = next;
          try {
            await _saveSession();
          } catch (_) {
            session = null;
            rethrow;
          }
          _changed(sync: false);
        });
    _auth = AuthRemoteDataSource(_client);
    _sync = SyncRemoteDataSource(_client);
    _resetData();
  }

  final FinanceLocalDataSource _local;
  final SessionStore _sessionStore;
  final ApiClient api;
  late final SessionClient _client;
  late final AuthRemoteDataSource _auth;
  late final SyncRemoteDataSource _sync;
  final ChangeTracker _changes = ChangeTracker();

  static const storageKey = FinanceLocalDataSource.dataKey;
  static const defaultRates = {
    'VND': 1.0,
    'USD': 25400.0,
    'EUR': 27500.0,
    'GBP': 32500.0,
    'JPY': 165.0,
    'CNY': 3500.0,
  };
  static const _defaultCategories = [
    MoneyCategory('food', 'Ăn uống', false, 0),
    MoneyCategory('life', 'Sinh hoạt', false, 1),
    MoneyCategory('house', 'Nhà cửa', false, 2),
    MoneyCategory('self', 'Bản thân', false, 3),
    MoneyCategory('transport', 'Đi lại', false, 4),
    MoneyCategory('health', 'Sức khỏe', false, 5),
    MoneyCategory('child', 'Con cái', false, 6),
    MoneyCategory('salary', 'Lương', true, 7),
    MoneyCategory('bonus', 'Thưởng', true, 8),
    MoneyCategory('business', 'Kinh doanh', true, 11),
    MoneyCategory('other_income', 'Thu nhập khác', true, 12),
  ];

  late List<MoneyWallet> _wallets;
  late List<MoneyEntry> _entries;
  late List<MoneyBudget> _budgets;
  late List<MoneyCategory> _categories;
  late List<MoneyPerson> _people;
  late List<RecurringRule> _recurring;

  @override
  String currency = 'VND';
  @override
  Map<String, double> rates = Map.of(defaultRates);
  String displayName = 'Bạn';
  bool hideBalance = false;
  @override
  bool excludeSavingsFromTotal = false;
  bool remindersEnabled = false, debtReminders = true;
  bool budgetAlertsEnabled = true;
  List<int> reminderMinutes = [20 * 60];
  List<SpendingReminder> _reminders = [];
  List<SpendingReminder> get reminders => UnmodifiableListView(_reminders);
  void Function(FinanceProvider p)? onScheduleChanged;
  void Function(List<(MoneyWallet, MoneyEntry)> activity)? onWalletActivity;
  void Function(MoneyBudget budget, String label, double excess)? onBudgetExceeded;
  String? recurringError;
  String? storageError;
  @override
  int dataRevision = 0;

  String get serverUrl => ApiClient.defaultBaseUrl;
  AccountSession? session;
  @override
  bool syncing = false;
  String? syncError;
  DateTime? lastSync;

  Timer? _scheduleTimer;
  Timer? _syncTimer;
  Future<void> _pendingSave = Future.value();
  bool _corruptStorage = false;
  bool _disposed = false;
  bool _profileDirty = false;
  AccountSnapshot? _pendingSnapshot;
  Object? _modelCache;
  static int _sequence = 0;

  @override
  List<MoneyWallet> get wallets => UnmodifiableListView(_wallets);
  @override
  List<MoneyEntry> get entries => UnmodifiableListView(_entries);
  @override
  List<MoneyCategory> get categories => UnmodifiableListView(_categories);
  @override
  List<MoneyPerson> get people => UnmodifiableListView(_people);
  @override
  List<MoneyBudget> get budgets => UnmodifiableListView(_budgets);
  @override
  List<RecurringRule> get recurring => UnmodifiableListView(_recurring);

  bool get emailVerified => session?.emailVerified ?? true;
  @override
  bool get signedIn => session != null;
  @override
  String? get accountId => session?.userId;
  @override
  int get pendingChanges => _changes.length + (_profileDirty ? 1 : 0);
  bool get needsLoginDecision => _pendingSnapshot != null;

  String newId() => '${DateTime.now().microsecondsSinceEpoch}_${_sequence++}';

  @override
  T cached<T>(T Function() build) {
    final value = _modelCache;
    if (value is T) return value;
    final created = build();
    _modelCache = created;
    return created;
  }

  void _resetData() {
    _wallets = [const MoneyWallet(id: 'cash', name: 'Tiền mặt')];
    _entries = [];
    _budgets = [];
    _categories = List.of(_defaultCategories);
    _people = [const MoneyPerson('self', 'Bản thân', 'Cá nhân')];
    _recurring = [];
    rates = Map.of(defaultRates);
    displayName = 'Bạn';
    currency = 'VND';
    hideBalance = false;
    excludeSavingsFromTotal = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _syncTimer?.cancel();
    _scheduleTimer?.cancel();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> restore() async {
    Map<String, dynamic>? saved;
    // dữ liệu cũ hỏng thì không ghi đè, để còn khôi phục
    try {
      saved = _local.read();
      if (saved != null) _applySaved(saved);
    } catch (_) {
      _corruptStorage = true;
      storageError = 'Không đọc được dữ liệu đã lưu. Vui lòng kiểm tra bản sao lưu trước khi tiếp tục.';
      return;
    }

    final oldSession = AccountSession.fromJson(saved?['session'], defaultBaseUrl: ApiClient.defaultBaseUrl);
    try {
      final raw = await _sessionStore.read();
      if (raw != null) {
        session = AccountSession.fromJson(jsonDecode(raw), defaultBaseUrl: ApiClient.defaultBaseUrl);
        if (session == null) throw const FormatException('Phiên đăng nhập không hợp lệ.');
      } else if (oldSession != null) {
        session = oldSession;
        await _saveSession();
      }
    } on Exception {
      session = null;
      storageError = 'Không thể truy cập kho bảo mật của thiết bị. Vui lòng đăng nhập lại.';
    }

    if (saved?.containsKey('session') == true) {
      try {
        if (!await _local.write(_toJson())) {
          storageError = 'Chưa thể xóa phiên đăng nhập cũ khỏi bộ nhớ ứng dụng.';
        }
      } on Exception {
        storageError = 'Chưa thể xóa phiên đăng nhập cũ khỏi bộ nhớ ứng dụng.';
      }
    }
    _notify();
  }

  void _applySaved(Map<String, dynamic> j) {
    final saved = AccountSnapshot(j);
    final wallets = saved.wallets, entries = saved.entries, categories = saved.categories;
    final people = saved.people, budgets = saved.budgets, recurring = saved.recurring;
    final reminders = ((j['reminderMinutes'] as List?) ?? const [1200]).map((v) => (v as num).toInt()).toList();
    _wallets = wallets;
    _entries = entries;
    _categories = categories;
    _people = people;
    _budgets = budgets;
    _recurring = recurring;
    rates = _readRates(j['rates']);
    remindersEnabled = j['remindersEnabled'] == true;
    debtReminders = j['debtReminders'] != false;
    budgetAlertsEnabled = j['budgetAlertsEnabled'] != false;
    reminderMinutes = reminders;
    _reminders = [
      for (final r in (j['spendingReminders'] as List?) ?? const [])
        SpendingReminder.fromJson((r as Map).cast<String, dynamic>())
    ];
    displayName = j['displayName'] ?? 'Bạn';
    currency = j['currency'] ?? 'VND';
    hideBalance = j['hideBalance'] ?? false;
    excludeSavingsFromTotal = j['excludeSavingsFromTotal'] == true;
    _changes.restore((j['dirty'] as List?) ?? const []);
    _profileDirty = j['profileDirty'] == true;
    lastSync = DateTime.tryParse('${j['lastSync'] ?? ''}')?.toLocal();
  }

  Future<void> flush() => _pendingSave;
  void retrySave() => _changed(sync: false);

  Map<String, dynamic> _toJson() => {
        'wallets': _wallets.map((v) => v.toJson()).toList(),
        'entries': _entries.map((v) => v.toJson()).toList(),
        'categories': _categories.map((v) => v.toJson()).toList(),
        'people': _people.map((v) => v.toJson()).toList(),
        'budgets': _budgets.map((v) => v.toJson()).toList(),
        'recurring': _recurring.map((v) => v.toJson()).toList(),
        'rates': rates,
        'remindersEnabled': remindersEnabled,
        'debtReminders': debtReminders,
        'budgetAlertsEnabled': budgetAlertsEnabled,
        'reminderMinutes': reminderMinutes,
        'spendingReminders': _reminders.map((r) => r.toJson()).toList(),
        'displayName': displayName,
        'currency': currency,
        'hideBalance': hideBalance,
        'excludeSavingsFromTotal': excludeSavingsFromTotal,
        'dirty': _changes.keys,
        'profileDirty': _profileDirty,
        'lastSync': lastSync?.toUtc().toIso8601String(),
      };

  Future<void> _saveSession() async {
    try {
      final current = session;
      if (current == null) {
        await _sessionStore.clear();
      } else {
        await _sessionStore.write(jsonEncode(current.toJson()));
      }
    } on Exception {
      storageError = 'Không thể lưu phiên đăng nhập an toàn trên thiết bị.';
      _notify();
      throw const ApiException(0, 'SECURE_STORAGE', 'Không thể lưu phiên đăng nhập an toàn trên thiết bị.');
    }
  }

  // dataChanged: false khi chỉ trạng thái sao lưu đổi, khỏi tính lại phân tích
  void _changed({bool sync = true, bool dataChanged = true}) {
    if (_corruptStorage) {
      _notify();
      return;
    }

    final data = _toJson();
    _pendingSave = _pendingSave.then((_) async {
      if (_local.persistent) {
        storageError = await _local.write(data) ? null : 'Chưa lưu được trên thiết bị. Hãy kiểm tra dung lượng trống.';
      }
      _notify();
    });
    if (sync && session != null) _scheduleSync();
    if (onScheduleChanged != null) {
      _scheduleTimer?.cancel();
      _scheduleTimer = Timer(const Duration(seconds: 2), () {
        if (!_disposed) onScheduleChanged?.call(this);
      });
    }
    if (dataChanged) {
      _modelCache = null;
      dataRevision++;
    }
    _notify();
  }

  void _mark(String entity, String id) {
    if (session != null) _changes.mark(entity, id);
  }

  void _markProfile() {
    if (session != null) _profileDirty = true;
  }

  static Map<String, double> _readRates(Object? v) {
    final result = Map.of(defaultRates);
    if (v is Map) {
      v.forEach((k, value) {
        if (value is num && value > 0) result['$k'] = value.toDouble();
      });
    }
    result['VND'] = 1;
    return result;
  }

  void _put<T>(List<T> list, T value, bool Function(T) sameId) {
    final index = list.indexWhere(sameId);
    if (index < 0) {
      list.add(value);
    } else {
      list[index] = value;
    }
  }

  void setRate(String unit, double value) {
    if (unit == 'VND' || !value.isFinite || value <= 0) throw ArgumentError('Tỷ giá phải lớn hơn 0.');
    rates[unit] = value;
    _markProfile();
    _changed();
  }

  void setReminders({bool? enabled, bool? debts, bool? budgetAlerts, List<int>? minutes}) {
    remindersEnabled = enabled ?? remindersEnabled;
    debtReminders = debts ?? debtReminders;
    budgetAlertsEnabled = budgetAlerts ?? budgetAlertsEnabled;
    if (minutes != null) reminderMinutes = (minutes.toSet().toList()..sort());
    _changed(sync: false);
  }

  void saveReminder(SpendingReminder r) {
    if (r.title.trim().isEmpty) throw ArgumentError('Nhập nội dung cần nhắc.');
    _put(_reminders, r, (x) => x.id == r.id);
    _changed(sync: false);
  }

  void deleteReminder(String id) {
    _reminders.removeWhere((r) => r.id == id);
    _changed(sync: false);
  }

  void preferences({String? name, String? unit, bool? hidden}) {
    if (name != null && name.trim().isNotEmpty) displayName = name.trim();
    currency = unit ?? currency;
    hideBalance = hidden ?? hideBalance;
    _markProfile();
    _changed();
  }

  void setExcludeSavingsFromTotal(bool excluded) {
    if (excludeSavingsFromTotal == excluded) return;
    excludeSavingsFromTotal = excluded;
    _changed(sync: false);
  }

  void saveWallet(MoneyWallet value) {
    checkWallet(value);
    _put(_wallets, value, (w) => w.id == value.id);
    _mark('wallets', value.id);
    _changed();
  }

  // ghi phần chênh lệch thành khoản thu/chi, nhờ vậy lịch sử số dư vẫn khớp với giao dịch
  MoneyEntry adjustBalance(String walletId, double actual, {bool excluded = true, DateTime? date}) {
    if (!actual.isFinite) throw ArgumentError('Nhập số dư hợp lệ.');
    final diff = actual - balance(walletId);
    if (diff.abs() < 0.5) throw ArgumentError('Số dư đã khớp, không cần điều chỉnh.');
    final e = MoneyEntry(
        id: newId(),
        kind: diff > 0 ? EntryKind.income : EntryKind.expense,
        amount: diff.abs(),
        walletId: walletId,
        adjustment: true,
        note: 'Điều chỉnh số dư',
        date: date ?? DateTime.now(),
        excluded: excluded);
    saveEntry(e);
    return e;
  }

  void deleteWallet(String id, {bool cascade = false}) {
    checkWalletRemovable(id, cascade: cascade);
    bool usesWallet(String walletId, String? destinationId) => walletId == id || destinationId == id;
    for (final e in _entries.where((e) => usesWallet(e.walletId, e.destinationId))) {
      _mark('entries', e.id);
    }
    for (final b in _budgets.where((b) => b.walletId == id)) {
      _mark('budgets', b.id);
    }
    for (final r in _recurring.where((r) => usesWallet(r.walletId, r.destinationId))) {
      _mark('recurring', r.id);
    }
    _entries.removeWhere((e) => usesWallet(e.walletId, e.destinationId));
    _budgets.removeWhere((b) => b.walletId == id);
    _recurring.removeWhere((r) => usesWallet(r.walletId, r.destinationId));
    _wallets.removeWhere((v) => v.id == id);
    _mark('wallets', id);
    _changed();
  }

  void saveEntry(MoneyEntry value) {
    checkEntry(value);
    final previous = value.kind.isExpense && !value.excluded ? _overBudgetIds(value.date) : null;
    _put(_entries, value, (e) => e.id == value.id);
    _mark('entries', value.id);
    _changed();
    _notifyNewOverruns(previous, value.date);
  }

  void deleteEntry(String id) {
    _entries.removeWhere((e) => e.id == id);
    _mark('entries', id);
    _changed();
  }

  void setPhoto(String entryId, String? path) {
    final i = _entries.indexWhere((e) => e.id == entryId);
    if (i < 0) return;
    _entries[i] = _entries[i].copyWith(photo: path, clearPhoto: path == null);
    _changed(sync: false);
  }

  void saveRecurring(RecurringRule r) {
    checkRecurring(r);
    _put(_recurring, r, (v) => v.id == r.id);
    _mark('recurring', r.id);
    recurringError = null;
    _changed();
  }

  void deleteRecurring(String id) {
    _recurring.removeWhere((r) => r.id == id);
    _mark('recurring', id);
    _changed();
  }

  int runRecurring({DateTime? now}) {
    final until = now ?? DateTime.now();
    var created = 0;
    final fresh = <MoneyEntry>[];
    for (var i = 0; i < _recurring.length; i++) {
      var rule = _recurring[i];
      if (!rule.active) continue;
      bool pastEnd(DateTime d) => rule.endDate != null && dateOnly(d).isAfter(dateOnly(rule.endDate!));
      var next = rule.upcoming;
      var guard = 0;
      var changed = false;
      while (!next.isAfter(until) && guard++ < 400 && !pastEnd(next)) {
        final id = rule.occurrenceId(next);
        if (!_entries.any((e) => e.id == id)) {
          final occurrence = MoneyEntry(
              id: id,
              kind: rule.kind,
              amount: rule.amount,
              walletId: rule.walletId,
              date: next,
              destinationId: rule.destinationId,
              categoryId: rule.categoryId,
              personId: rule.personId,
              note: rule.note,
              recurringId: rule.id);
          // tạo lỗi (ví dụ ví hết tiền) thì dừng quy tắc này và báo người dùng
          try {
            saveEntry(occurrence);
            fresh.add(occurrence);
            created++;
          } on ArgumentError catch (e) {
            recurringError =
                'Không tạo được giao dịch định kỳ "${rule.note.isEmpty ? rule.kind.label : rule.note}": ${e.message}';
            rule = rule.copyWith(active: false);
            changed = true;
            break;
          }
        }
        next = rule.nextAfter(next);
        changed = true;
      }
      if (rule.active && pastEnd(next)) {
        rule = rule.copyWith(active: false);
        changed = true;
      }
      if (changed) {
        _recurring[i] = rule.copyWith(nextDate: next);
        _mark('recurring', rule.id);
      }
    }
    if (created > 0 || recurringError != null) _changed();
    _reportActivity(fresh);
    return created;
  }

  void saveCategory(MoneyCategory c) {
    checkCategory(c);
    _put(_categories, c, (v) => v.id == c.id);
    _mark('categories', c.id);
    _changed();
  }

  void deleteCategory(String id) {
    checkCategoryRemovable(id);
    _categories.removeWhere((c) => c.id == id);
    _mark('categories', id);
    _changed();
  }

  void savePerson(MoneyPerson p) {
    checkPerson(p);
    _put(_people, p, (v) => v.id == p.id);
    _mark('people', p.id);
    _changed();
  }

  void deletePerson(String id) {
    checkPersonRemovable(id);
    _people.removeWhere((p) => p.id == id);
    _mark('people', id);
    _changed();
  }

  void saveBudget(MoneyBudget b) {
    checkBudget(b);
    final previous = _overBudgetIds(b.month);
    _put(_budgets, b, (v) => v.id == b.id);
    _mark('budgets', b.id);
    _changed();
    _notifyNewOverruns(previous, b.month);
  }

  // Cảnh báo khi ngân sách vừa vượt hạn mức
  Set<String>? _overBudgetIds([DateTime? month]) {
    if (!budgetAlertsEnabled || onBudgetExceeded == null) return null;
    return {for (final budget in budgetOverruns(month: month).keys) budget.id};
  }

  void _notifyNewOverruns(Set<String>? previous, [DateTime? month]) {
    if (previous == null) return;
    for (final entry in budgetOverruns(month: month).entries) {
      final budget = entry.key;
      if (previous.contains(budget.id)) continue;
      final label = category(budget.categoryId)?.name ?? 'Tổng chi';
      onBudgetExceeded?.call(budget, label, entry.value);
    }
  }

  void deleteBudget(String id) {
    _budgets.removeWhere((b) => b.id == id);
    _mark('budgets', id);
    _changed();
  }

  int copyBudgets(DateTime from, DateTime to, {String? unit}) {
    final source = _budgets.where((b) =>
        b.month.year == from.year &&
        b.month.month == from.month &&
        b.periodStart == DateTime(from.year, from.month) &&
        b.periodEnd == DateTime(from.year, from.month + 1, 0) &&
        b.currency == (unit ?? currency));
    var count = 0;
    for (final b in source.toList()) {
      final copy = MoneyBudget(
          id: newId(),
          categoryId: b.categoryId,
          month: DateTime(to.year, to.month),
          amount: b.amount,
          walletId: b.walletId,
          currency: b.currency,
          income: b.income);
      if (budgetError(copy) != null) continue;
      saveBudget(copy);
      count++;
    }
    return count;
  }

  Future<String?> checkServer() => api
      .send('GET', serverUrl, '/health')
      .then<String?>((r) => r['status'] == 'ok' ? null : 'Không kết nối được, vui lòng thử lại sau.')
      .onError<ApiException>((e, _) => e.message);

  Future<bool> signIn({required String email, required String password}) async =>
      _startSession(await _auth.login(email.trim().toLowerCase(), password));

  Future<Map<String, dynamic>> register({required String name, required String email, required String password}) =>
      _auth.register(name.trim().replaceAll(RegExp(r'\s+'), ' '), email.trim().toLowerCase(), password);

  Future<void> verifyEmail(String token) => _auth.verifyEmail(token);

  Future<Map<String, dynamic>> forgotPassword(String email) => _auth.forgotPassword(email.trim());

  Future<void> validateResetToken(String token) => _auth.validateResetToken(token);

  Future<void> resetPassword(String token, String newPassword, String confirmPassword) =>
      _auth.resetPassword(token, newPassword, confirmPassword);

  Future<Map<String, dynamic>> resendVerification(String email) => _auth.resendVerification(email.trim());

  Future<void> changePassword(String oldPassword, String newPassword) async {
    final r = await _auth.changePassword(oldPassword, newPassword);
    session = session!.withToken(r['token'] as String, refresh: r['refreshToken'] as String?);
    await _saveSession();
    syncError = null;
    _changed(sync: false);
  }

  Future<Map<String, dynamic>> _signedInRequest(String method, String path,
      {Object? body, required bool pushFirst, required String offlineMessage, Duration? timeout}) async {
    if (session == null) throw ApiException(0, 'OFFLINE', offlineMessage);
    if (pushFirst && pendingChanges > 0) await syncNow(pull: false);
    return _client.send(method, path, body: body, timeout: timeout);
  }

  @override
  Future<Map<String, dynamic>> aiRequest(String method, String path,
          {Object? body, bool pushFirst = true, Duration? timeout}) =>
      _signedInRequest(method, '/ai$path',
          body: body,
          pushFirst: pushFirst,
          timeout: timeout,
          offlineMessage: 'Đăng nhập để dùng đầy đủ tính năng Trợ lý AI.');

  @override
  Stream<Map<String, dynamic>> aiStream(String path, {Object? body}) async* {
    if (session == null) throw const ApiException(0, 'OFFLINE', 'Đăng nhập để dùng đầy đủ tính năng Trợ lý AI.');
    if (pendingChanges > 0) await syncNow(pull: false);
    yield* _client.events('/ai$path', body: body);
  }

  @override
  Future<Map<String, dynamic>> bankRequest(String method, String path, {Object? body}) =>
      _signedInRequest(method, '/bank$path',
          body: body, pushFirst: true, offlineMessage: 'Đăng nhập để tự động ghi nhận chuyển khoản.');

  Future<bool> _startSession(Map<String, dynamic> r) async {
    final user = r['user'] as Map<String, dynamic>;
    session = AccountSession(
        baseUrl: serverUrl,
        token: r['token'] as String,
        email: '${user['email']}',
        userId: '${user['id']}',
        refreshToken: r['refreshToken'] as String?,
        emailVerified: user['emailVerified'] != false);
    try {
      await _saveSession();
    } catch (_) {
      session = null;
      rethrow;
    }
    displayName = '${user['name'] ?? displayName}';
    syncError = null;
    final AccountSnapshot snapshot;
    // tải dữ liệu lỗi thì hủy đăng nhập
    try {
      snapshot = AccountSnapshot(await _sync.fetchSnapshot());
    } catch (_) {
      session = null;
      await _saveSession();
      rethrow;
    }
    if (!snapshot.hasData) {
      await _uploadAllLocal();
      return false;
    }
    if (_localHasData) {
      _pendingSnapshot = snapshot;
      _notify();
      return true;
    }
    _applySnapshot(snapshot);
    return false;
  }

  void cancelLogin() {
    _pendingSnapshot = null;
    session = null;
    _notify();
  }

  Future<void> resolveLogin({required bool useAccount}) async {
    final snapshot = _pendingSnapshot;
    _pendingSnapshot = null;
    if (session == null) return;
    if (useAccount && snapshot != null) {
      _applySnapshot(snapshot);
    } else {
      await _uploadAllLocal();
    }
  }

  bool get _localHasData =>
      _entries.isNotEmpty ||
      _recurring.isNotEmpty ||
      _budgets.isNotEmpty ||
      _wallets.length > 1 ||
      _people.length > 1 ||
      _wallets.any((w) => w.opening != 0);

  Future<void> _uploadAllLocal() async {
    final all = <String, Iterable<dynamic>>{
      'wallets': _wallets,
      'categories': _categories,
      'people': _people,
      'entries': _entries,
      'budgets': _budgets,
      'recurring': _recurring,
    };
    all.forEach((entity, items) {
      for (final item in items) {
        _mark(entity, item.id as String);
      }
    });
    _changed(sync: false);
    await syncNow();
  }

  // chỉ báo giao dịch từ máy khác hoặc ngân hàng; lần tải đầu không báo kẻo dồn thông báo
  void _reportActivity(Iterable<MoneyEntry> fresh) {
    final activity = [
      for (final e in fresh)
        for (final id in {e.walletId, if (e.destinationId != null) e.destinationId!})
          if (findWallet(id) case final w? when w.notify) (w, e)
    ];
    if (activity.isNotEmpty) onWalletActivity?.call(activity);
  }

  void _applySnapshot(AccountSnapshot s, {bool notifyBudgetChanges = false}) {
    final firstSync = lastSync == null;
    final previous = notifyBudgetChanges && !firstSync ? _overBudgetIds() : null;
    final known = {for (final e in _entries) e.id};
    final photos = {
      for (final e in _entries)
        if (e.photo != null) e.id: e.photo!
    };
    _wallets = s.wallets;
    _categories = s.categories;
    _people = s.people;
    _entries = [for (final e in s.entries) photos[e.id] == null ? e : e.copyWith(photo: photos[e.id])];
    _budgets = s.budgets;
    _recurring = s.recurring;
    final user = s.user;
    if (user != null) {
      displayName = '${user['name'] ?? displayName}';
      currency = '${user['currency'] ?? currency}';
      hideBalance = user['hideBalance'] == true;
      if (user['rates'] is Map) rates = _readRates(user['rates']);
      final current = session;
      if (current != null && user['emailVerified'] != null) {
        session = current.withToken(current.token, verified: user['emailVerified'] != false);
      }
    }
    _changes.clear();
    _profileDirty = false;
    lastSync = DateTime.now();
    syncError = null;
    _changed(sync: false);
    if (!firstSync) _reportActivity(_entries.where((e) => !known.contains(e.id)));
    _notifyNewOverruns(previous);
  }

  void _scheduleSync() {
    _syncTimer?.cancel();
    _syncTimer = Timer(const Duration(milliseconds: 800), () => syncNow(pull: false));
  }

  Future<void> syncNow({bool pull = true}) async {
    if (session == null || syncing) return;
    syncing = true;
    _notify();
    try {
      await _push();
      if (pull && _changes.isEmpty && !_profileDirty) {
        final snapshot = AccountSnapshot(await _sync.fetchSnapshot());
        if (_changes.isEmpty && !_profileDirty) _applySnapshot(snapshot, notifyBudgetChanges: true);
      }
      lastSync = DateTime.now();
      syncError = null;
    } on ApiException catch (e) {
      syncError = e.isUnauthorized ? 'Phiên đăng nhập đã hết hạn. Vui lòng đăng xuất và đăng nhập lại.' : e.message;
    } finally {
      syncing = false;
      _changed(sync: false, dataChanged: false);
    }
  }

  Map<String, dynamic>? _jsonOf(String entity, String id) {
    final Iterable<dynamic> list = switch (entity) {
      'wallets' => _wallets,
      'categories' => _categories,
      'people' => _people,
      'recurring' => _recurring,
      'entries' => _entries,
      _ => _budgets,
    };
    for (final v in list) {
      if (v.id == id) return (v.toJson() as Map).cast<String, dynamic>();
    }
    return null;
  }

  // đánh dấu trước khi gửi để thay đổi lúc đang chờ vẫn được gửi lần sau
  Future<void> _pushProfile() async {
    _profileDirty = false;
    try {
      await _auth.updateProfile({
        if (validateName(displayName) == null) 'name': displayName,
        'currency': currency,
        'hideBalance': hideBalance,
        'rates': rates,
      });
    } catch (_) {
      _profileDirty = true;
      rethrow;
    }
  }

  Future<void> _push() async {
    if (_profileDirty) await _pushProfile();
    if (_changes.isEmpty) return;
    final (:ops, :versions) = _changes.pending(_jsonOf);
    try {
      await _sync.pushBatch([for (final op in ops) op.toJson()]);
      _changes.acknowledge(ops, versions);
    } on ApiException catch (e) {
      // máy chủ đã lưu một phần: bỏ phần đó khỏi hàng chờ
      final applied = e.body?['applied'];
      if (applied is! int) rethrow;
      _changes.acknowledge(ops.take(applied), versions);
      throw ApiException(e.status, e.code, 'Chưa lưu được một thay đổi: ${e.message}');
    }
  }

  Future<void> discardLocalChanges() async {
    if (session == null) return;
    _changes.clear();
    _profileDirty = false;
    await syncNow();
  }

  Future<void> signOut({bool revoke = true}) async {
    _syncTimer?.cancel();
    final current = session;
    if (revoke && current != null) {
      await _auth.logout(refreshToken: current.refreshToken).onError<ApiException>((_, __) {});
    }
    session = null;
    _pendingSnapshot = null;
    _changes.clear();
    _profileDirty = false;
    lastSync = null;
    syncError = null;
    _resetData();
    _reminders.clear();
    await _pendingSave;
    await _sessionStore.clear();
    await _local.clear();
    onScheduleChanged?.call(this);
    _notify();
  }

  Future<void> deleteAccount(String password) async {
    await _auth.deleteAccount(password);
    await signOut(revoke: false);
  }
}
