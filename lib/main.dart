import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_notification_listener/flutter_notification_listener.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kPaymentPortName = 'pocketsplit_payment_port';

const List<String> kCategories = [
  'Food',
  'Hostel & Bills',
  'Travel',
  'Shopping',
  'Other',
];

const List<String> kPaymentPackageHints = [
  'com.naviapp', // Navi UPI
  'paisa',       // Google Pay
  'phonepe',
  'paytm',
  'amazon',
  'upi',
  'bhim',
  'cred',
  'dreamplug',
  'supermoney',
  'fampay',
  'slice',
  'mobikwik',
  'freecharge',
  'messaging',   // Google / Samsung / OEM Messages
  'mms',
  'sms',
  'sbi',
  'hdfc',
  'icici',
  'axis',
  'kotak',
  'yono',
  'bank',
];

IconData categoryIcon(String cat) {
  switch (cat) {
    case 'Food':
      return Icons.restaurant;
    case 'Hostel & Bills':
      return Icons.home_work;
    case 'Travel':
      return Icons.directions_bus;
    case 'Shopping':
      return Icons.shopping_bag;
    default:
      return Icons.receipt_long;
  }
}

String guessCategory(String text) {
  final t = text.toLowerCase();
  if (RegExp(
    r'zomato|swiggy|mess|canteen|cafe|tea|coffee|pizza|biryani|food|bakery|hotel|juice|snacks',
  ).hasMatch(t)) {
    return 'Food';
  }
  if (RegExp(
    r'uber|ola|rapido|auto|bus|irctc|train|petrol|fuel|metro|redbus',
  ).hasMatch(t)) {
    return 'Travel';
  }
  if (RegExp(
    r'hostel|rent|jio|airtel|vi |bsnl|wifi|recharge|bill|laundry|electricity',
  ).hasMatch(t)) {
    return 'Hostel & Bills';
  }
  if (RegExp(
    r'amazon|flipkart|myntra|blinkit|zepto|instamart|mart|store|bazaar',
  ).hasMatch(t)) {
    return 'Shopping';
  }
  return 'Other';
}

class ParsedPayment {
  final double amount;
  final String merchant;
  final String category;

  ParsedPayment({
    required this.amount,
    required this.merchant,
    required this.category,
  });
}

ParsedPayment? parsePaymentNotification(String rawText) {
  final text = rawText.replaceAll('\n', ' ').trim();
  final lower = text.toLowerCase();

  // 1. Ignore OTPs, failed payments, refunds, collect requests, and Navi promos
  const ignoreWords = [
    'otp',
    'failed',
    'declined',
    'insufficient',
    'reversed',
    'refund',
    'cashback',
    'navi coins',
    'coins',
    'reward',
    'won ',
    'scratch',
    'claim',
    'offer',
    'bonus',
    'refer',
    'loan',
    'insurance',
    'starting at',
    'up to',
    'upto',
    'unlock',
    'requested',
    'requesting',
    'collect request',
    'payment request',
    'due on',
    'bill generated',
  ];
  if (ignoreWords.any((w) => lower.contains(w))) return null;

  // 2. Require a clear debit / outgoing payment signal
  const debitWords = [
    'debited',
    'paid',
    'sent',
    'money sent',
    'spent',
    'deducted',
    'transferred',
    'withdrawn',
    'payment of',
    'payment successful',
    'trf to',
  ];
  final hasDebit = debitWords.any((w) => lower.contains(w));

  // Ignore incoming credits (while allowing bank SMSes like "debited ...; RAMESH credited")
  const creditWords = [
    'received',
    'credited to your',
    'credited with',
    'has been credited',
    'deposited',
  ];
  if (!hasDebit ||
      (creditWords.any((w) => lower.contains(w)) && !lower.contains('debited'))) {
    return null;
  }

  // 3. Extract INR amount (supports "Rs. 240", "₹150", "INR 99.50", and "debited by 150.0")
  final currencyMatch = RegExp(
    r'(?:rs\.?|inr|₹)\s*([0-9,]+(?:\.[0-9]{1,2})?)',
    caseSensitive: false,
  ).firstMatch(text);
  final debitByMatch = RegExp(
    r'(?:debited by|paid|sent|spent|deducted|payment of)\s*(?:rs\.?|inr|₹)?\s*([0-9,]+(?:\.[0-9]{1,2})?)',
    caseSensitive: false,
  ).firstMatch(text);

  final amtStr = (currencyMatch?.group(1) ?? debitByMatch?.group(1))
      ?.replaceAll(',', '');
  final amount = double.tryParse(amtStr ?? '');
  if (amount == null || amount <= 0 || amount > 500000) return null;

  // 4. Extract and clean merchant name
  final merchMatch = RegExp(
    r'(?:paid to|trf to|transferred to|sent to|to|at|vpa)\s+([A-Za-z0-9 &._@-]{2,28})',
    caseSensitive: false,
  ).firstMatch(text);

  String merchant = merchMatch?.group(1)?.trim() ?? 'UPI Payment';
  merchant = merchant
      .replaceAll(
        RegExp(
          r'\s+(?:successful|successfully|completed|done|on|via|using|through|with|ref|refno|upi|from|date|if|avl|bal)\b.*$',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'[.,;:\-]+$'), '')
      .trim();
  if (merchant.length < 2) merchant = 'UPI Payment';

  return ParsedPayment(
    amount: amount,
    merchant: merchant,
    category: guessCategory('$merchant $text'),
  );
}

/// Runs in a background isolate even when PocketSplit is closed
@pragma('vm:entry-point')
void paymentNotificationCallback(NotificationEvent evt) async {
  WidgetsFlutterBinding.ensureInitialized();

  final pkg = (evt.packageName ?? '').toLowerCase();
  if (pkg.contains('pocket_split')) return;

  final isTargetApp = kPaymentPackageHints.any((hint) => pkg.contains(hint));
  if (!isTargetApp) return;

  final combined = '${evt.title ?? ''} ${evt.text ?? ''}'.trim();
  if (combined.isEmpty) return;

  final parsed = parsePaymentNotification(combined);
  if (parsed == null) return;

  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();

  final raw = prefs.getString('expenses_v1');
  final List<Expense> expenses = [];
  if (raw != null && raw.isNotEmpty) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    for (final item in decoded) {
      expenses.add(Expense.fromJson(item as Map<String, dynamic>));
    }
  }

  // Deduplicate: skip if the same amount was logged within the last 2 minutes
  // (e.g., Navi UPI alert + bank debit SMS for the same payment)
  final now = DateTime.now();
  final isDuplicate = expenses.any((e) {
    final diff = now.difference(e.date).inSeconds.abs();
    return diff <= 120 && (e.amount - parsed.amount).abs() < 0.01;
  });
  if (isDuplicate) return;

  final expense = Expense(
    id: now.millisecondsSinceEpoch.toString(),
    merchant: parsed.merchant,
    amount: parsed.amount,
    category: parsed.category,
    date: now,
    autoDetected: true,
  );

  expenses.insert(0, expense);
  await prefs.setString(
    'expenses_v1',
    jsonEncode(expenses.map((e) => e.toJson()).toList()),
  );

  // Background Supabase sync if configured
  final supaUrl = (prefs.getString('supabase_url') ?? '').trim();
  final supaKey = (prefs.getString('supabase_key') ?? '').trim();
  if (supaUrl.isNotEmpty && supaKey.isNotEmpty) {
    try {
      await http.post(
        Uri.parse('$supaUrl/rest/v1/expenses'),
        headers: {
          'apikey': supaKey,
          'Authorization': 'Bearer $supaKey',
          'Content-Type': 'application/json',
          'Prefer': 'resolution=merge-duplicates',
        },
        body: jsonEncode(expense.toSupabaseJson()),
      );
    } catch (_) {}
  }

  // Refresh open UI immediately
  final sendPort = IsolateNameServer.lookupPortByName(kPaymentPortName);
  sendPort?.send(expense.id);
}

void main() => runApp(const PocketSplitApp());

class PocketSplitApp extends StatelessWidget {
  const PocketSplitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PocketSplit',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00BFA5),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class Expense {
  final String id;
  final String merchant;
  final double amount;
  final String category;
  final DateTime date;
  final List<String> splitWith;
  final List<String> settled;
  final bool autoDetected;

  Expense({
    required this.id,
    required this.merchant,
    required this.amount,
    required this.category,
    required this.date,
    this.splitWith = const [],
    this.settled = const [],
    this.autoDetected = false,
  });

  double get perPersonShare =>
      splitWith.isEmpty ? amount : amount / (splitWith.length + 1);

  Map<String, dynamic> toJson() => {
        'id': id,
        'merchant': merchant,
        'amount': amount,
        'category': category,
        'date': date.toIso8601String(),
        'split_with': splitWith,
        'settled': settled,
        'auto_detected': autoDetected,
      };

  Map<String, dynamic> toSupabaseJson() => {
        'id': id,
        'merchant': merchant,
        'amount': amount,
        'category': category,
        'date': date.toIso8601String(),
        'split_with': splitWith,
        'settled': settled,
      };

  factory Expense.fromJson(Map<String, dynamic> map) => Expense(
        id: map['id'].toString(),
        merchant: map['merchant']?.toString() ?? 'Expense',
        amount: (map['amount'] as num?)?.toDouble() ?? 0.0,
        category: kCategories.contains(map['category'])
            ? map['category'].toString()
            : 'Other',
        date: DateTime.tryParse(map['date']?.toString() ?? '') ?? DateTime.now(),
        splitWith: List<String>.from(map['split_with'] ?? const []),
        settled: List<String>.from(map['settled'] ?? const []),
        autoDetected: map['auto_detected'] == true,
      );

  Expense copyWith({
    List<String>? splitWith,
    List<String>? settled,
  }) =>
      Expense(
        id: id,
        merchant: merchant,
        amount: amount,
        category: category,
        date: date,
        splitWith: splitWith ?? this.splitWith,
        settled: settled ?? this.settled,
        autoDetected: autoDetected,
      );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tabIndex = 0;
  List<Expense> _expenses = [];
  double _monthlyBudget = 5000;
  String _geminiKey = '';
  String _supabaseUrl = '';
  String _supabaseKey = '';
  bool _syncing = false;

  bool _listenerHasPermission = false;
  bool _listenerRunning = false;
  final ReceivePort _uiPort = ReceivePort();

  final _budgetCtrl = TextEditingController();
  final _geminiCtrl = TextEditingController();
  final _supaUrlCtrl = TextEditingController();
  final _supaKeyCtrl = TextEditingController();

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _hasSupabase =>
      _supabaseUrl.trim().isNotEmpty && _supabaseKey.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadData();
    _initAutoDetect();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    IsolateNameServer.removePortNameMapping(kPaymentPortName);
    _uiPort.close();
    _budgetCtrl.dispose();
    _geminiCtrl.dispose();
    _supaUrlCtrl.dispose();
    _supaKeyCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reloadLocalExpenses();
      _refreshListenerStatus();
    }
  }

  Future<void> _initAutoDetect() async {
    if (!_isAndroid) return;

    IsolateNameServer.removePortNameMapping(kPaymentPortName);
    IsolateNameServer.registerPortWithName(_uiPort.sendPort, kPaymentPortName);
    _uiPort.listen((_) async {
      await _reloadLocalExpenses();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Payment auto-detected and logged!')),
        );
      }
    });

    await NotificationsListener.initialize(
      callbackHandle: paymentNotificationCallback,
    );
    await _refreshListenerStatus();
  }

  Future<void> _refreshListenerStatus() async {
    if (!_isAndroid) return;
    final hasPerm = await NotificationsListener.hasPermission ?? false;
    final running = await NotificationsListener.isRunning ?? false;
    if (!mounted) return;
    setState(() {
      _listenerHasPermission = hasPerm;
      _listenerRunning = running;
    });
  }

  Future<void> _toggleAutoDetect() async {
    if (!_isAndroid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Auto-detection runs on Android APK (not web preview).'),
        ),
      );
      return;
    }

    if (_listenerRunning) {
      await NotificationsListener.stopService();
      await _refreshListenerStatus();
      return;
    }

    // Android 13+ requires POST_NOTIFICATIONS for the foreground service banner
    await Permission.notification.request();

    final hasPerm = await NotificationsListener.hasPermission ?? false;
    if (!hasPerm) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enable Notification Access for PocketSplit, then come back.',
            ),
          ),
        );
      }
      await NotificationsListener.openPermissionSettings();
      return;
    }

    await NotificationsListener.startService(
      foreground: true,
      title: 'PocketSplit Auto-Detect',
      description: 'Watching for Navi, UPI & bank payment alerts',
    );
    await _refreshListenerStatus();
  }

  Future<void> _reloadLocalExpenses() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString('expenses_v1');
    final List<Expense> loaded = [];
    if (raw != null && raw.isNotEmpty) {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        loaded.add(Expense.fromJson(item as Map<String, dynamic>));
      }
    }
    if (mounted) {
      setState(() => _expenses = loaded);
    }
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    await _reloadLocalExpenses();

    setState(() {
      _monthlyBudget = prefs.getDouble('monthly_budget') ?? 5000;
      _geminiKey = prefs.getString('gemini_key') ?? '';
      _supabaseUrl = prefs.getString('supabase_url') ?? '';
      _supabaseKey = prefs.getString('supabase_key') ?? '';
      _budgetCtrl.text = _monthlyBudget.toStringAsFixed(0);
      _geminiCtrl.text = _geminiKey;
      _supaUrlCtrl.text = _supabaseUrl;
      _supaKeyCtrl.text = _supabaseKey;
    });

    if (_hasSupabase) {
      await _pullFromSupabase(silent: true);
    }
  }

  Future<void> _saveLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'expenses_v1',
      jsonEncode(_expenses.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final newBudget = double.tryParse(_budgetCtrl.text.trim()) ?? 5000;
    await prefs.setDouble('monthly_budget', newBudget);
    await prefs.setString('gemini_key', _geminiCtrl.text.trim());
    await prefs.setString(
      'supabase_url',
      _supaUrlCtrl.text.trim().replaceAll(RegExp(r'/$'), ''),
    );
    await prefs.setString('supabase_key', _supaKeyCtrl.text.trim());

    setState(() {
      _monthlyBudget = newBudget;
      _geminiKey = _geminiCtrl.text.trim();
      _supabaseUrl = _supaUrlCtrl.text.trim().replaceAll(RegExp(r'/$'), '');
      _supabaseKey = _supaKeyCtrl.text.trim();
    });

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved')),
    );
  }

  Map<String, String> get _supaHeaders => {
        'apikey': _supabaseKey,
        'Authorization': 'Bearer $_supabaseKey',
        'Content-Type': 'application/json',
        'Prefer': 'resolution=merge-duplicates',
      };

  Future<void> _syncUpsert(Expense e) async {
    if (!_hasSupabase) return;
    try {
      await http.post(
        Uri.parse('$_supabaseUrl/rest/v1/expenses'),
        headers: _supaHeaders,
        body: jsonEncode(e.toSupabaseJson()),
      );
    } catch (_) {}
  }

  Future<void> _syncDelete(String id) async {
    if (!_hasSupabase) return;
    try {
      await http.delete(
        Uri.parse('$_supabaseUrl/rest/v1/expenses?id=eq.$id'),
        headers: _supaHeaders,
      );
    } catch (_) {}
  }

  Future<void> _pullFromSupabase({bool silent = false}) async {
    if (!_hasSupabase) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Add Supabase URL & Anon Key first')),
        );
      }
      return;
    }

    setState(() => _syncing = true);
    try {
      final res = await http.get(
        Uri.parse('$_supabaseUrl/rest/v1/expenses?select=*&order=date.desc'),
        headers: _supaHeaders,
      );
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List<dynamic>;
        final remote =
            list.map((e) => Expense.fromJson(e as Map<String, dynamic>)).toList();
        setState(() => _expenses = remote);
        await _saveLocal();
        if (!silent && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Synced ${remote.length} expenses from cloud')),
          );
        }
      } else if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Supabase error: ${res.statusCode}')),
        );
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sync failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _addExpense(Expense e) async {
    setState(() => _expenses.insert(0, e));
    await _saveLocal();
    await _syncUpsert(e);
  }

  Future<void> _deleteExpense(String id) async {
    setState(() => _expenses.removeWhere((e) => e.id == id));
    await _saveLocal();
    await _syncDelete(id);
  }

  Future<void> _updateSplitFriends(Expense e) async {
    final ctrl = TextEditingController(text: e.splitWith.join(', '));
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Split "${e.merchant}"'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Friends (comma-separated)',
            hintText: 'Ravi, Kiran',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Save Split'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (result == null) return;
    final friends = result
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final keptSettled = e.settled.where((f) => friends.contains(f)).toList();
    final updated = e.copyWith(splitWith: friends, settled: keptSettled);
    final idx = _expenses.indexWhere((x) => x.id == e.id);
    if (idx != -1) {
      setState(() => _expenses[idx] = updated);
      await _saveLocal();
      await _syncUpsert(updated);
    }
  }

  Future<void> _toggleSettled(Expense e, String friend) async {
    final updatedSettled = List<String>.from(e.settled);
    if (updatedSettled.contains(friend)) {
      updatedSettled.remove(friend);
    } else {
      updatedSettled.add(friend);
    }
    final updated = e.copyWith(settled: updatedSettled);
    final idx = _expenses.indexWhere((x) => x.id == e.id);
    if (idx != -1) {
      setState(() => _expenses[idx] = updated);
      await _saveLocal();
      await _syncUpsert(updated);
    }
  }

  void _openAddSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddExpenseSheet(
        geminiKey: _geminiKey,
        onSave: _addExpense,
      ),
    );
  }

  double get _thisMonthTotal {
    final now = DateTime.now();
    return _expenses
        .where((e) => e.date.year == now.year && e.date.month == now.month)
        .fold(0.0, (sum, e) => sum + e.amount);
  }

  String _fmtDate(DateTime d) => '${d.day}/${d.month}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildDashboard(),
      _buildSplitsTab(),
      _buildSettingsTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('PocketSplit'),
        actions: [
          if (_hasSupabase)
            IconButton(
              icon: _syncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_sync),
              tooltip: 'Sync with Supabase',
              onPressed: _syncing ? null : () => _pullFromSupabase(),
            ),
        ],
      ),
      body: pages[_tabIndex],
      floatingActionButton: _tabIndex == 2
          ? null
          : FloatingActionButton.extended(
              onPressed: _openAddSheet,
              icon: const Icon(Icons.add),
              label: const Text('Add Expense'),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet),
            label: 'Expenses',
          ),
          NavigationDestination(
            icon: Icon(Icons.group_outlined),
            selectedIcon: Icon(Icons.group),
            label: 'Splits',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _buildAutoDetectBanner() {
    final active = _listenerRunning && _listenerHasPermission;
    return Card(
      color: active
          ? Colors.teal.withValues(alpha: 0.18)
          : Colors.amber.withValues(alpha: 0.12),
      child: ListTile(
        leading: Icon(
          active ? Icons.sensors : Icons.sensors_off,
          color: active ? Colors.tealAccent : Colors.amber,
        ),
        title: Text(
          active ? 'Auto-Detect Payments: ON' : 'Auto-Detect Payments: OFF',
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
        subtitle: Text(
          active
              ? 'Catching Navi, GPay, PhonePe, Paytm & bank alerts'
              : 'Tap to auto-log payments when notifications arrive',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Switch(
          value: active,
          onChanged: (_) => _toggleAutoDetect(),
        ),
      ),
    );
  }

  Widget _buildDashboard() {
    final spent = _thisMonthTotal;
    final ratio = _monthlyBudget > 0 ? (spent / _monthlyBudget) : 0.0;
    final progressColor = ratio >= 1.0
        ? Colors.redAccent
        : (ratio >= 0.8 ? Colors.amber : Colors.tealAccent);

    final Map<String, double> byCategory = {};
    for (final e in _expenses) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amount;
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        _buildAutoDetectBanner(),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('This Month', style: TextStyle(fontSize: 15)),
                    Text(
                      'Budget: ₹${_monthlyBudget.toStringAsFixed(0)}',
                      style: TextStyle(color: Colors.grey.shade400),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '₹${spent.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: ratio.clamp(0.0, 1.0),
                  color: progressColor,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                ),
                if (ratio >= 0.8) ...[
                  const SizedBox(height: 8),
                  Text(
                    ratio >= 1.0
                        ? 'Over budget by ₹${(spent - _monthlyBudget).toStringAsFixed(0)}'
                        : 'Heads up: ${(ratio * 100).toStringAsFixed(0)}% of monthly budget used',
                    style: TextStyle(color: progressColor, fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (byCategory.isNotEmpty) ...[
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: byCategory.entries.map((entry) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Chip(
                    avatar: Icon(categoryIcon(entry.key), size: 16),
                    label: Text(
                      '${entry.key}: ₹${entry.value.toStringAsFixed(0)}',
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Recent Expenses',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            Text(
              'Tap any item to split',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_expenses.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Center(
              child: Text(
                'No expenses yet.\nTurn on Auto-Detect above or tap "Add Expense".',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade400),
              ),
            ),
          )
        else
          ..._expenses.map((e) {
            return Dismissible(
              key: ValueKey(e.id),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                color: Colors.redAccent,
                child: const Icon(Icons.delete, color: Colors.white),
              ),
              onDismissed: (_) => _deleteExpense(e.id),
              child: Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  onTap: () => _updateSplitFriends(e),
                  leading: CircleAvatar(child: Icon(categoryIcon(e.category))),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          e.merchant,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (e.autoDetected) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.teal.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Auto',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.tealAccent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  subtitle: Text(
                    e.splitWith.isEmpty
                        ? '${e.category} • ${_fmtDate(e.date)}'
                        : '${e.category} • Split ${e.splitWith.length + 1} ways (₹${e.perPersonShare.toStringAsFixed(0)} each)',
                  ),
                  trailing: Text(
                    '₹${e.amount.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildSplitsTab() {
    final splits = _expenses.where((e) => e.splitWith.isNotEmpty).toList();
    double totalOwed = 0;
    for (final e in splits) {
      for (final f in e.splitWith) {
        if (!e.settled.contains(f)) totalOwed += e.perPersonShare;
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Total Owed to You'),
                const SizedBox(height: 4),
                Text(
                  '₹${totalOwed.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: Colors.tealAccent,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Tap a friend below once they pay you back.',
                  style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (splits.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: Center(
              child: Text(
                'No shared expenses yet.\nTap any expense on the first tab to split it with friends.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade400),
              ),
            ),
          )
        else
          ...splits.map((e) {
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          e.merchant,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '₹${e.perPersonShare.toStringAsFixed(0)} / person',
                          style: const TextStyle(color: Colors.tealAccent),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: e.splitWith.map((friend) {
                        final isPaid = e.settled.contains(friend);
                        return FilterChip(
                          selected: isPaid,
                          label: Text(isPaid ? '$friend (Paid)' : friend),
                          onSelected: (_) => _toggleSettled(e, friend),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Budget & Integrations',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _budgetCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Monthly Budget (₹)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _geminiCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Gemini API Key (for AI receipt & SMS parsing)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _supaUrlCtrl,
          decoration: const InputDecoration(
            labelText: 'Supabase Project URL (optional cloud sync)',
            hintText: 'https://xxxx.supabase.co',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _supaKeyCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Supabase Anon Key (optional cloud sync)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _saveSettings,
          icon: const Icon(Icons.save),
          label: const Text('Save Settings'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _syncing ? null : () => _pullFromSupabase(),
          icon: const Icon(Icons.cloud_download),
          label: const Text('Pull Expenses from Supabase'),
        ),
      ],
    );
  }
}

class _AddExpenseSheet extends StatefulWidget {
  final String geminiKey;
  final Future<void> Function(Expense) onSave;

  const _AddExpenseSheet({
    required this.geminiKey,
    required this.onSave,
  });

  @override
  State<_AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends State<_AddExpenseSheet> {
  final _smsCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _friendsCtrl = TextEditingController();
  String _category = 'Food';
  bool _loadingAi = false;

  @override
  void dispose() {
    _smsCtrl.dispose();
    _merchantCtrl.dispose();
    _amountCtrl.dispose();
    _friendsCtrl.dispose();
    super.dispose();
  }

  void _parseOfflineSms(String text) {
    final parsed = parsePaymentNotification(text);
    setState(() {
      if (parsed != null) {
        _amountCtrl.text = parsed.amount.toString();
        _merchantCtrl.text = parsed.merchant;
        _category = parsed.category;
      } else {
        final amtMatch = RegExp(
          r'(?:rs\.?|inr|₹)\s*([0-9,]+(?:\.[0-9]{1,2})?)',
          caseSensitive: false,
        ).firstMatch(text);
        if (amtMatch != null) {
          _amountCtrl.text = amtMatch.group(1)!.replaceAll(',', '');
        }
        _category = guessCategory(text);
      }
    });
  }

  Future<void> _parseWithGemini({String? sms, Uint8List? imageBytes}) async {
    if (widget.geminiKey.isEmpty) {
      if (sms != null) {
        _parseOfflineSms(sms);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Extracted offline (add Gemini key for AI mode)'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Add a Gemini API key in Settings to scan receipts'),
          ),
        );
      }
      return;
    }

    setState(() => _loadingAi = true);
    try {
      final parts = >[
        {
          'text':
              'Extract expense details from this ${imageBytes != null ? "receipt image" : "UPI/bank SMS"}. '
                  'Return ONLY valid JSON with keys: '
                  '"amount" (number in INR), "merchant" (short string), '
                  '"category" (must be one of: Food, Hostel & Bills, Travel, Shopping, Other).'
                  '${sms != null ? "\nSMS: $sms" : ""}',
        }
      ];
      if (imageBytes != null) {
        parts.add({
          'inline_data': {
            'mime_type': 'image/jpeg',
            'data': base64Encode(imageBytes),
          }
        });
      }

      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${widget.geminiKey}',
      );
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {'parts': parts}
          ],
          'generationConfig': {'responseMimeType': 'application/json'},
        }),
      );

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        String raw = decoded['candidates'][0]['content']['parts'][0]['text']
            .toString()
            .trim();
        raw = raw.replaceAll(RegExp(r'^```json\s*|\s*```$'), '').trim();
        final parsed = jsonDecode(raw) as Map<String, dynamic>;

        setState(() {
          if (parsed['amount'] != null) {
            _amountCtrl.text = parsed['amount'].toString();
          }
          if (parsed['merchant'] != null) {
            _merchantCtrl.text = parsed['merchant'].toString();
          }
          if (kCategories.contains(parsed['category'])) {
            _category = parsed['category'].toString();
          }
        });
      } else {
        if (sms != null) _parseOfflineSms(sms);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('AI parse failed (${res.statusCode}), used fallback'),
          ),
        );
      }
    } catch (e) {
      if (sms != null) _parseOfflineSms(sms);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) setState(() => _loadingAi = false);
    }
  }

  Future<void> _pickReceipt(ImageSource source) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 1200,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await _parseWithGemini(imageBytes: bytes);
  }

  Future<void> _submit() async {
    final amount = double.tryParse(_amountCtrl.text.replaceAll(',', '').trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid amount')),
      );
      return;
    }

    final friends = _friendsCtrl.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final expense = Expense(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      merchant: _merchantCtrl.text.trim().isEmpty
          ? _category
          : _merchantCtrl.text.trim(),
      amount: amount,
      category: _category,
      date: DateTime.now(),
      splitWith: friends,
    );

    await widget.onSave(expense);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Log Expense',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _smsCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Paste UPI / Bank SMS',
                hintText: 'e.g. Payment of Rs. 240 to Zomato successful',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.auto_awesome),
                  tooltip: 'Auto-extract',
                  onPressed: _loadingAi
                      ? null
                      : () => _parseWithGemini(sms: _smsCtrl.text),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _loadingAi ? null : () => _pickReceipt(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Scan Bill'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loadingAi
                        ? null
                        : () => _pickReceipt(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Upload Bill'),
                  ),
                ),
              ],
            ),
            if (_loadingAi) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ],
            const Divider(height: 24),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _amountCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Amount (₹)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _category,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                    ),
                    items: kCategories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _category = v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _merchantCtrl,
              decoration: const InputDecoration(
                labelText: 'Merchant / Note',
                hintText: 'e.g. Mess Bill, Zomato, Auto',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _friendsCtrl,
              decoration: const InputDecoration(
                labelText: 'Split with Friends (optional)',
                hintText: 'Comma-separated: Ravi, Kiran',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _submit,
              child: const Text('Save Expense'),
            ),
          ],
        ),
      ),
    );
  }
}
