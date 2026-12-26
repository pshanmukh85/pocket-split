import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_notification_listener/flutter_notification_listener.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'animations.dart';
import 'themes.dart';

const String kPaymentPortName = 'pocketsplit_payment_port';

const String kSupabaseSetupSql = '''-- PocketSplit v4.0 Supabase Setup SQL
create table if not exists public.expenses (
  id text primary key,
  merchant text not null,
  amount double precision not null,
  category text not null default 'Other',
  date timestamptz not null default now(),
  split_with jsonb not null default '[]'::jsonb,
  settled jsonb not null default '[]'::jsonb
);

alter table public.expenses enable row level security;

drop policy if exists "Allow app sync on expenses" on public.expenses;
create policy "Allow app sync on expenses"
  on public.expenses
  for all
  to anon, authenticated
  using (true)
  with check (true);
''';

const List<String> kCategories = [
  'Food',
  'Hostel & Bills',
  'Travel',
  'Shopping',
  'Investments & SIP',
  'Other',
];

const List<String> kPaymentModes = ['Cash', 'UPI', 'Card'];

const List<String> kMonthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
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
  'groww',
];

const List<FloatingNavItem> kNavItems = [
  FloatingNavItem(
    icon: Icons.account_balance_wallet_outlined,
    activeIcon: Icons.account_balance_wallet,
    label: 'Expenses',
  ),
  FloatingNavItem(
    icon: Icons.pie_chart_outline,
    activeIcon: Icons.pie_chart,
    label: 'Charts',
  ),
  FloatingNavItem(
    icon: Icons.group_outlined,
    activeIcon: Icons.group,
    label: 'Splits',
  ),
  FloatingNavItem(
    icon: Icons.settings_outlined,
    activeIcon: Icons.settings,
    label: 'Settings',
  ),
];

class QuickTemplate {
  final String id;
  final String label;
  final String merchant;
  final double amount;
  final String category;
  final String paymentMode;
  final bool isFixed;

  const QuickTemplate({
    required this.id,
    required this.label,
    required this.merchant,
    required this.amount,
    required this.category,
    required this.paymentMode,
    this.isFixed = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'merchant': merchant,
        'amount': amount,
        'category': category,
        'payment_mode': paymentMode,
        'is_fixed': isFixed,
      };

  factory QuickTemplate.fromJson(Map<String, dynamic> map) {
    final amt = (map['amount'] as num?)?.toDouble() ?? 0.0;
    final merch = map['merchant']?.toString() ?? 'Quick Spend';
    final rawLabel = map['label']?.toString().trim() ?? '';
    final amtText = amt % 1 == 0 ? amt.toStringAsFixed(0) : amt.toStringAsFixed(2);
    return QuickTemplate(
      id: map['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
      label: rawLabel.isEmpty ? '$merch ₹$amtText' : rawLabel,
      merchant: merch,
      amount: amt,
      category: kCategories.contains(map['category'])
          ? map['category'].toString()
          : 'Other',
      paymentMode: kPaymentModes.contains(map['payment_mode'])
          ? map['payment_mode'].toString()
          : 'Cash',
      isFixed: map['is_fixed'] == true,
    );
  }
}

const List<QuickTemplate> kQuickTemplates = [
  QuickTemplate(
    id: 'tpl_chai',
    label: 'Chai ₹15',
    merchant: 'Chai',
    amount: 15,
    category: 'Food',
    paymentMode: 'Cash',
  ),
  QuickTemplate(
    id: 'tpl_auto',
    label: 'Auto ₹30',
    merchant: 'Auto Fare',
    amount: 30,
    category: 'Travel',
    paymentMode: 'Cash',
  ),
  QuickTemplate(
    id: 'tpl_snacks',
    label: 'Snacks ₹50',
    merchant: 'Snacks',
    amount: 50,
    category: 'Food',
    paymentMode: 'Cash',
  ),
  QuickTemplate(
    id: 'tpl_mess',
    label: 'Mess ₹80',
    merchant: 'Mess Meal',
    amount: 80,
    category: 'Food',
    paymentMode: 'UPI',
  ),
  QuickTemplate(
    id: 'tpl_print',
    label: 'Print ₹20',
    merchant: 'Xerox & Print',
    amount: 20,
    category: 'Other',
    paymentMode: 'Cash',
  ),
];

Map<String, String> buildSupabaseHeaders(String key) {
  final clean = key.trim();
  return {
    'apikey': clean,
    if (!clean.startsWith('sb_publishable_'))
      'Authorization': 'Bearer $clean',
    'Content-Type': 'application/json',
    'Prefer': 'resolution=merge-duplicates',
  };
}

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
    case 'Investments & SIP':
      return Icons.trending_up;
    default:
      return Icons.receipt_long;
  }
}

Color categoryColor(String cat) {
  switch (cat) {
    case 'Food':
      return const Color(0xFFFF7043);
    case 'Hostel & Bills':
      return const Color(0xFF42A5F5);
    case 'Travel':
      return const Color(0xFFAB47BC);
    case 'Shopping':
      return const Color(0xFFFFCA28);
    case 'Investments & SIP':
      return const Color(0xFF00E676);
    default:
      return const Color(0xFF26A69A);
  }
}

IconData paymentModeIcon(String mode) {
  switch (mode) {
    case 'Cash':
      return Icons.payments_outlined;
    case 'Card':
      return Icons.credit_card;
    default:
      return Icons.qr_code_2;
  }
}

Color paymentModeColor(String mode) {
  switch (mode) {
    case 'Cash':
      return const Color(0xFF66BB6A);
    case 'Card':
      return const Color(0xFF42A5F5);
    default:
      return const Color(0xFF26C6DA);
  }
}

bool isFixedPaymentText(String text) {
  final t = text.toLowerCase();
  return RegExp(
    r'autopay|auto-pay|auto pay|e-mandate|emandate|mandate|nach|\becs\b|'
    r'\bsip\b|mutual fund|\bmf\b|groww|iccl|bse star|kuvera|zerodha|coin |'
    r'jiofiber|jio fiber|jio postpaid|postpaid|broadband|fibernet|xstream|internet bill|'
    r'hostel fee|mess fee|\brent\b|electricity bill|\bemi\b|'
    r'netflix|spotify|youtube premium|amazon prime|icloud|google one|subscription',
  ).hasMatch(t);
}

String guessCategory(String text) {
  final t = text.toLowerCase();
  if (RegExp(
    r'\bsip\b|mutual fund|\bmf\b|groww|iccl|bse star|zerodha|kuvera|nifty|etf|stock|nse|bse',
  ).hasMatch(t)) {
    return 'Investments & SIP';
  }
  if (RegExp(
    r'hostel|rent|jio|airtel|vi |bsnl|wifi|broadband|fiber|postpaid|recharge|bill|laundry|electricity|netflix|spotify|subscription|emi',
  ).hasMatch(t)) {
    return 'Hostel & Bills';
  }
  if (RegExp(
    r'zomato|swiggy|mess|canteen|cafe|tea|chai|coffee|pizza|biryani|food|bakery|hotel|juice|snacks',
  ).hasMatch(t)) {
    return 'Food';
  }
  if (RegExp(
    r'uber|ola|rapido|auto|bus|irctc|train|petrol|fuel|metro|redbus',
  ).hasMatch(t)) {
    return 'Travel';
  }
  if (RegExp(
    r'amazon|flipkart|myntra|blinkit|zepto|instamart|mart|store|bazaar',
  ).hasMatch(t)) {
    return 'Shopping';
  }
  return 'Other';
}

Uri buildUpiUri({
  required String upiId,
  required String payeeName,
  required double amount,
  required String note,
}) {
  final cleanId = upiId.replaceAll(RegExp(r'\s+'), '');
  final cleanName =
      payeeName.trim().isEmpty ? 'PocketSplit' : payeeName.trim();
  final rawNote = note.trim().isEmpty ? 'PocketSplit settle' : note.trim();
  final shortNote = rawNote.length > 50 ? rawNote.substring(0, 50) : rawNote;

  return Uri.parse(
    'upi://pay?pa=$cleanId'
    '&pn=${Uri.encodeComponent(cleanName)}'
    '&am=${amount.toStringAsFixed(2)}'
    '&cu=INR'
    '&tn=${Uri.encodeComponent(shortNote)}',
  );
}

class ParsedPayment {
  final double amount;
  final String merchant;
  final String category;
  final bool isFixed;

  ParsedPayment({
    required this.amount,
    required this.merchant,
    required this.category,
    this.isFixed = false,
  });
}

ParsedPayment? parsePaymentNotification(String rawText) {
  final text = rawText.replaceAll('\n', ' ').trim();
  final lower = text.toLowerCase();

  // 1. Ignore OTPs, failed payments, refunds, promos, and 24-hr pre-debit AutoPay reminders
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
    'will be debited',
    'to be debited',
    'upcoming',
    'scheduled',
    'reminder',
    'mandate created',
    'mandate registered',
    'mandate approved',
    'mandate paused',
    'mandate revoked',
    'mandate cancelled',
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
    'autopay',
    'auto-pay',
    'mandate executed',
  ];
  final hasDebit = debitWords.any((w) => lower.contains(w));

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

  // 3. Extract INR amount
  final currencyMatch = RegExp(
    r'(?:rs\.?|inr|₹)\s*([0-9,]+(?:\.[0-9]{1,2})?)',
    caseSensitive: false,
  ).firstMatch(text);
  final debitByMatch = RegExp(
    r'(?:debited by|paid|sent|spent|deducted|payment of|autopay of)\s*(?:rs\.?|inr|₹)?\s*([0-9,]+(?:\.[0-9]{1,2})?)',
    caseSensitive: false,
  ).firstMatch(text);

  final amtStr = (currencyMatch?.group(1) ?? debitByMatch?.group(1))
      ?.replaceAll(',', '');
  final amount = double.tryParse(amtStr ?? '');
  if (amount == null || amount <= 0 || amount > 500000) return null;

  // 4. Extract and clean merchant name (word boundaries avoid matching "auto pay" or "for Rs 50")
  final merchMatch = RegExp(
    r'\b(?:paid to|trf to|transferred to|sent to|to|at|vpa|for)\s+(?!(?:rs\.?|inr|₹)\b)([A-Za-z0-9 &._@-]{2,28})',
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

  final combined = '$merchant $text';
  final category = guessCategory(combined);
  final isFixed =
      isFixedPaymentText(combined) || category == 'Investments & SIP';

  return ParsedPayment(
    amount: amount,
    merchant: merchant,
    category: category,
    isFixed: isFixed,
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

  // Deduplicate same amount within 2 minutes (Navi push + bank SMS)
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
    paymentMode: 'UPI',
    autoDetected: true,
    isFixed: parsed.isFixed,
  );

  expenses.insert(0, expense);
  await prefs.setString(
    'expenses_v1',
    jsonEncode(expenses.map((e) => e.toJson()).toList()),
  );

  final supaUrl = (prefs.getString('supabase_url') ?? '').trim();
  final supaKey = (prefs.getString('supabase_key') ?? '').trim();
  if (supaUrl.isNotEmpty && supaKey.isNotEmpty) {
    try {
      await http.post(
        Uri.parse('$supaUrl/rest/v1/expenses'),
        headers: buildSupabaseHeaders(supaKey),
        body: jsonEncode(expense.toSupabaseJson()),
      );
    } catch (_) {}
  }

  final sendPort = IsolateNameServer.lookupPortByName(kPaymentPortName);
  sendPort?.send(expense.id);
}

void main() => runApp(const PocketSplitApp());

class PocketSplitApp extends StatefulWidget {
  const PocketSplitApp({super.key});

  @override
  State<PocketSplitApp> createState() => _PocketSplitAppState();
}

class _PocketSplitAppState extends State<PocketSplitApp> {
  final ThemeController _themeController = ThemeController();

  @override
  void initState() {
    super.initState();
    _themeController.load();
  }

  @override
  void dispose() {
    _themeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) {
        return MaterialApp(
          title: 'PocketSplit',
          debugShowCheckedModeBanner: false,
          theme: _themeController.buildThemeData(),
          themeAnimationDuration: const Duration(milliseconds: 380),
          themeAnimationCurve: Curves.easeOutCubic,
          home: AnimatedSplashOverlay(
            child: HomeScreen(themeController: _themeController),
          ),
        );
      },
    );
  }
}

class Expense {
  final String id;
  final String merchant;
  final double amount;
  final String category;
  final DateTime date;
  final String paymentMode;
  final List<String> splitWith;
  final List<String> settled;
  final bool autoDetected;
  final bool isFixed;

  Expense({
    required this.id,
    required this.merchant,
    required this.amount,
    required this.category,
    required this.date,
    this.paymentMode = 'UPI',
    this.splitWith = const [],
    this.settled = const [],
    this.autoDetected = false,
    this.isFixed = false,
  });

  double get perPersonShare =>
      splitWith.isEmpty ? amount : amount / (splitWith.length + 1);

  Map<String, dynamic> toJson() => {
        'id': id,
        'merchant': merchant,
        'amount': amount,
        'category': category,
        'date': date.toIso8601String(),
        'payment_mode': paymentMode,
        'split_with': splitWith,
        'settled': settled,
        'auto_detected': autoDetected,
        'is_fixed': isFixed,
      };

  // Keeps compatibility with the v1 Supabase table schema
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
        paymentMode: kPaymentModes.contains(map['payment_mode'])
            ? map['payment_mode'].toString()
            : 'UPI',
        splitWith: List<String>.from(map['split_with'] ?? const []),
        settled: List<String>.from(map['settled'] ?? const []),
        autoDetected: map['auto_detected'] == true,
        isFixed: map['is_fixed'] == true,
      );

  Expense copyWith({
    String? merchant,
    double? amount,
    String? category,
    DateTime? date,
    String? paymentMode,
    List<String>? splitWith,
    List<String>? settled,
    bool? autoDetected,
    bool? isFixed,
  }) =>
      Expense(
        id: id,
        merchant: merchant ?? this.merchant,
        amount: amount ?? this.amount,
        category: category ?? this.category,
        date: date ?? this.date,
        paymentMode: paymentMode ?? this.paymentMode,
        splitWith: splitWith ?? this.splitWith,
        settled: settled ?? this.settled,
        autoDetected: autoDetected ?? this.autoDetected,
        isFixed: isFixed ?? this.isFixed,
      );
}

class SavingsGoal {
  final String id;
  final String title;
  final double target;
  final double saved;

  SavingsGoal({
    required this.id,
    required this.title,
    required this.target,
    this.saved = 0,
  });

  double get progress => target > 0 ? (saved / target).clamp(0.0, 1.0) : 0.0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'target': target,
        'saved': saved,
      };

  factory SavingsGoal.fromJson(Map<String, dynamic> map) => SavingsGoal(
        id: map['id'].toString(),
        title: map['title']?.toString() ?? 'Goal',
        target: (map['target'] as num?)?.toDouble() ?? 1000,
        saved: (map['saved'] as num?)?.toDouble() ?? 0,
      );

  SavingsGoal copyWith({double? saved}) => SavingsGoal(
        id: id,
        title: title,
        target: target,
        saved: saved ?? this.saved,
      );
}

class ExtraFund {
  final String id;
  final String source;
  final double amount;
  final DateTime date;
  final String paymentMode;

  ExtraFund({
    required this.id,
    required this.source,
    required this.amount,
    required this.date,
    this.paymentMode = 'UPI',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'source': source,
        'amount': amount,
        'date': date.toIso8601String(),
        'payment_mode': paymentMode,
      };

  factory ExtraFund.fromJson(Map<String, dynamic> map) => ExtraFund(
        id: map['id'].toString(),
        source: map['source']?.toString() ?? 'Extra Money',
        amount: (map['amount'] as num?)?.toDouble() ?? 0.0,
        date: DateTime.tryParse(map['date']?.toString() ?? '') ?? DateTime.now(),
        paymentMode: kPaymentModes.contains(map['payment_mode'])
            ? map['payment_mode'].toString()
            : 'UPI',
      );
}


class DonutChartPainter extends CustomPainter {
  final Map<String, double> totals;
  final Color trackColor;
  final double progress;
  final double strokeWidth;

  DonutChartPainter({
    required this.totals,
    required this.trackColor,
    this.progress = 1.0,
    this.strokeWidth = 26,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    final sum = totals.values.fold(0.0, (a, b) => a + b);
    if (sum <= 0 || progress <= 0) return;

    final entries = totals.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    double startAngle = -math.pi / 2;
    final gap = entries.length > 1 ? 0.04 : 0.0;
    final maxSweep = 2 * math.pi * progress.clamp(0.0, 1.0);
    double drawn = 0;

    for (final entry in entries) {
      if (drawn >= maxSweep) break;
      final rawSweep = (entry.value / sum) * 2 * math.pi;
      final allowedSweep = math.min(rawSweep, maxSweep - drawn);
      final sweep = math.max(0.02, allowedSweep - gap);
      final paint = Paint()
        ..color = categoryColor(entry.key)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(rect, startAngle + gap / 2, sweep, false, paint);
      startAngle += rawSweep;
      drawn += rawSweep;
    }
  }

  @override
  bool shouldRepaint(covariant DonutChartPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.totals != totals ||
      oldDelegate.trackColor != trackColor;
}

class HomeScreen extends StatefulWidget {
  final ThemeController themeController;

  const HomeScreen({super.key, required this.themeController});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tabIndex = 0;
  bool _goingRight = true;
  DateTime _chartMonth = DateTime(DateTime.now().year, DateTime.now().month);
  String _chartScope = 'Daily'; // 'Daily', 'Fixed', 'All'
  List<Expense> _expenses = [];
  List<SavingsGoal> _goals = [];
  List<ExtraFund> _extraFunds = [];
  List<QuickTemplate> _quickTemplates = List<QuickTemplate>.from(kQuickTemplates);
  double _monthlyBudget = 5000;
  String _userUpiId = '';
  String _userUpiName = '';
  String _geminiKey = '';
  String _supabaseUrl = '';
  String _supabaseKey = '';
  Map<String, String> _friendUpiIds = {};

  String _searchQuery = '';
  String _modeFilter = 'All'; // 'All', 'Daily', 'Fixed', 'Cash', 'UPI', 'Card', 'Auto'
  String? _aiCoachInsight;
  bool _loadingCoach = false;
  bool _syncing = false;
  BurstEvent? _burstEvent;
  int _burstSeq = 0;

  bool _listenerHasPermission = false;
  bool _listenerRunning = false;
  Timer? _undoSnackBarTimer;
  final ReceivePort _uiPort = ReceivePort();

  final _dashboardScrollCtrl = ScrollController();
  final _searchCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  final _upiIdCtrl = TextEditingController();
  final _upiNameCtrl = TextEditingController();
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
    _undoSnackBarTimer?.cancel();
    _uiPort.close();
    _dashboardScrollCtrl.dispose();
    _searchCtrl.dispose();
    _budgetCtrl.dispose();
    _upiIdCtrl.dispose();
    _upiNameCtrl.dispose();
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

  void _triggerBurst({
    required String label,
    required Color color,
    required IconData icon,
  }) {
    if (!mounted) return;
    setState(() {
      _burstSeq++;
      _burstEvent = BurstEvent(
        id: _burstSeq,
        label: label,
        color: color,
        icon: icon,
      );
    });
  }

  Future<void> _initAutoDetect() async {
    if (!_isAndroid) return;

    IsolateNameServer.removePortNameMapping(kPaymentPortName);
    IsolateNameServer.registerPortWithName(_uiPort.sendPort, kPaymentPortName);
    _uiPort.listen((_) async {
      await _reloadLocalExpenses();
      if (mounted) {
        HapticFeedback.mediumImpact();
        _triggerBurst(
          label: 'Auto-Detected Payment!',
          color: Colors.tealAccent,
          icon: Icons.sensors,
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
    HapticFeedback.selectionClick();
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
    loaded.sort((a, b) => b.date.compareTo(a.date));
    if (mounted) {
      setState(() => _expenses = loaded);
    }
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    await _reloadLocalExpenses();

    final rawFriendUpis = prefs.getString('friend_upi_ids');
    final Map<String, String> parsedFriendUpis = {};
    if (rawFriendUpis != null && rawFriendUpis.isNotEmpty) {
      final decoded = jsonDecode(rawFriendUpis) as Map<String, dynamic>;
      decoded.forEach((k, v) => parsedFriendUpis[k] = v.toString());
    }

    final rawGoals = prefs.getString('savings_goals_v1');
    final List<SavingsGoal> parsedGoals = [];
    if (rawGoals != null && rawGoals.isNotEmpty) {
      final decoded = jsonDecode(rawGoals) as List<dynamic>;
      for (final item in decoded) {
        parsedGoals.add(SavingsGoal.fromJson(item as Map<String, dynamic>));
      }
    }

    final rawExtra = prefs.getString('extra_funds_v1');
    final List<ExtraFund> parsedExtra = [];
    if (rawExtra != null && rawExtra.isNotEmpty) {
      final decoded = jsonDecode(rawExtra) as List<dynamic>;
      for (final item in decoded) {
        parsedExtra.add(ExtraFund.fromJson(item as Map<String, dynamic>));
      }
    }
    parsedExtra.sort((a, b) => b.date.compareTo(a.date));

    final rawTemplates = prefs.getString('quick_templates_v1');
    List<QuickTemplate> parsedTemplates =
        List<QuickTemplate>.from(kQuickTemplates);
    if (rawTemplates != null) {
      try {
        final decoded = jsonDecode(rawTemplates) as List<dynamic>;
        parsedTemplates = decoded
            .map((item) => QuickTemplate.fromJson(item as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    setState(() {
      _monthlyBudget = prefs.getDouble('monthly_budget') ?? 5000;
      _userUpiId = prefs.getString('user_upi_id') ?? '';
      _userUpiName = prefs.getString('user_upi_name') ?? '';
      _geminiKey = prefs.getString('gemini_key') ?? '';
      _supabaseUrl = prefs.getString('supabase_url') ?? '';
      _supabaseKey = prefs.getString('supabase_key') ?? '';
      _friendUpiIds = parsedFriendUpis;
      _goals = parsedGoals;
      _extraFunds = parsedExtra;
      _quickTemplates = parsedTemplates;

      _budgetCtrl.text = _monthlyBudget.toStringAsFixed(0);
      _upiIdCtrl.text = _userUpiId;
      _upiNameCtrl.text = _userUpiName;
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

  Future<void> _saveGoals() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'savings_goals_v1',
      jsonEncode(_goals.map((g) => g.toJson()).toList()),
    );
  }

  Future<void> _saveExtraFunds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'extra_funds_v1',
      jsonEncode(_extraFunds.map((x) => x.toJson()).toList()),
    );
  }

  Future<void> _saveQuickTemplates() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'quick_templates_v1',
      jsonEncode(_quickTemplates.map((t) => t.toJson()).toList()),
    );
  }

  Future<void> _upsertQuickTemplate(QuickTemplate tpl) async {
    HapticFeedback.mediumImpact();
    setState(() {
      final idx = _quickTemplates.indexWhere((t) => t.id == tpl.id);
      if (idx != -1) {
        _quickTemplates[idx] = tpl;
      } else {
        _quickTemplates.add(tpl);
      }
    });
    await _saveQuickTemplates();
    if (mounted) {
      _triggerBurst(
        label: 'Saved "${tpl.label}"',
        color: Theme.of(context).colorScheme.primary,
        icon: Icons.bolt,
      );
    }
  }

  Future<void> _deleteQuickTemplate(String id) async {
    HapticFeedback.selectionClick();
    setState(() => _quickTemplates.removeWhere((t) => t.id == id));
    await _saveQuickTemplates();
  }

  Future<void> _moveQuickTemplate(int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= _quickTemplates.length) return;
    HapticFeedback.selectionClick();
    setState(() {
      final item = _quickTemplates.removeAt(index);
      _quickTemplates.insert(target, item);
    });
    await _saveQuickTemplates();
  }

  Future<void> _resetQuickTemplates() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _quickTemplates = List<QuickTemplate>.from(kQuickTemplates);
    });
    await _saveQuickTemplates();
    if (mounted) {
      _triggerBurst(
        label: 'Defaults Restored',
        color: Theme.of(context).colorScheme.primary,
        icon: Icons.restart_alt,
      );
    }
  }

  void _openQuickTemplatesManager() {
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _QuickTemplatesManagerSheet(
        getTemplates: () => _quickTemplates,
        onUpsert: _upsertQuickTemplate,
        onDelete: _deleteQuickTemplate,
        onMove: _moveQuickTemplate,
        onReset: _resetQuickTemplates,
      ),
    );
  }

  Future<void> _addExtraFund(ExtraFund fund) async {
    HapticFeedback.mediumImpact();
    setState(() {
      _extraFunds.insert(0, fund);
      _extraFunds.sort((a, b) => b.date.compareTo(a.date));
    });
    await _saveExtraFunds();
    if (mounted) {
      _triggerBurst(
        label: '+₹${fund.amount.toStringAsFixed(0)} Added to Month!',
        color: Colors.greenAccent,
        icon: Icons.savings,
      );
    }
  }

  Future<void> _deleteExtraFund(String id) async {
    HapticFeedback.selectionClick();
    setState(() => _extraFunds.removeWhere((x) => x.id == id));
    await _saveExtraFunds();
  }

  void _openExtraFundsSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ExtraFundsSheet(
        getMonthFunds: () => _thisMonthExtraFunds,
        getMonthExtraTotal: () => _thisMonthExtraTotal,
        baseBudget: _monthlyBudget,
        fmtDate: _fmtDate,
        onAdd: _addExtraFund,
        onDelete: _deleteExtraFund,
      ),
    );
  }

  Future<void> _saveFriendUpiIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('friend_upi_ids', jsonEncode(_friendUpiIds));
  }

  Future<void> _saveSettings() async {
    HapticFeedback.mediumImpact();
    final prefs = await SharedPreferences.getInstance();
    final newBudget = double.tryParse(_budgetCtrl.text.trim()) ?? 5000;
    final cleanSupaUrl = _supaUrlCtrl.text.trim().replaceAll(RegExp(r'/$'), '');

    await prefs.setDouble('monthly_budget', newBudget);
    await prefs.setString('user_upi_id', _upiIdCtrl.text.trim());
    await prefs.setString('user_upi_name', _upiNameCtrl.text.trim());
    await prefs.setString('gemini_key', _geminiCtrl.text.trim());
    await prefs.setString('supabase_url', cleanSupaUrl);
    await prefs.setString('supabase_key', _supaKeyCtrl.text.trim());

    setState(() {
      _monthlyBudget = newBudget;
      _userUpiId = _upiIdCtrl.text.trim();
      _userUpiName = _upiNameCtrl.text.trim();
      _geminiKey = _geminiCtrl.text.trim();
      _supabaseUrl = cleanSupaUrl;
      _supabaseKey = _supaKeyCtrl.text.trim();
    });

    if (!mounted) return;
    _triggerBurst(
      label: 'Settings Saved',
      color: Theme.of(context).colorScheme.primary,
      icon: Icons.check_circle,
    );
  }

  Map<String, String> get _supaHeaders => buildSupabaseHeaders(_supabaseKey);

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
        final localById = {for (final e in _expenses) e.id: e};
        final list = jsonDecode(res.body) as List<dynamic>;
        final Map<String, Expense> merged = {};

        for (final raw in list) {
          final e = Expense.fromJson(raw as Map<String, dynamic>);
          final local = localById[e.id];
          merged[e.id] = e.copyWith(
            paymentMode: local?.paymentMode ?? e.paymentMode,
            autoDetected: local?.autoDetected ?? e.autoDetected,
            isFixed: local?.isFixed ?? e.isFixed,
          );
        }

        // Preserve any local offline expenses not yet in Supabase and push them up
        final List<Expense> toPush = [];
        for (final local in _expenses) {
          if (!merged.containsKey(local.id)) {
            merged[local.id] = local;
            toPush.add(local);
          }
        }

        final combined = merged.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        if (mounted) {
          setState(() => _expenses = combined);
        }
        await _saveLocal();

        for (final pending in toPush) {
          await _syncUpsert(pending);
        }

        if (!silent && mounted) {
          _triggerBurst(
            label: toPush.isEmpty
                ? 'Synced ${combined.length} items'
                : 'Synced ${combined.length} (+${toPush.length} pushed)',
            color: Colors.tealAccent,
            icon: Icons.cloud_done,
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

  Future<void> _copySupabaseSql() async {
    await Clipboard.setData(const ClipboardData(text: kSupabaseSetupSql));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Copied exact Supabase SQL — paste & Run in Supabase SQL Editor',
          ),
        ),
      );
    }
  }

  Future<void> _upsertExpense(Expense e, {bool celebrate = true}) async {
    HapticFeedback.mediumImpact();
    final isUpdate = _expenses.any((x) => x.id == e.id);
    setState(() {
      final idx = _expenses.indexWhere((x) => x.id == e.id);
      if (idx != -1) {
        _expenses[idx] = e;
      } else {
        _expenses.insert(0, e);
      }
      _expenses.sort((a, b) => b.date.compareTo(a.date));
    });
    await _saveLocal();
    await _syncUpsert(e);

    if (celebrate && mounted) {
      _triggerBurst(
        label: isUpdate
            ? 'Updated ${e.merchant}'
            : '-₹${e.amount.toStringAsFixed(0)} • ${e.merchant}',
        color: e.isFixed
            ? const Color(0xFFB388FF)
            : categoryColor(e.category),
        icon: e.isFixed ? Icons.autorenew : categoryIcon(e.category),
      );
    }
  }

  Future<void> _deleteExpenseWithUndo(Expense removed) async {
    HapticFeedback.mediumImpact();
    setState(() => _expenses.removeWhere((e) => e.id == removed.id));
    await _saveLocal();
    await _syncDelete(removed.id);

    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    _undoSnackBarTimer?.cancel();
    messenger.clearSnackBars();
    final controller = messenger.showSnackBar(
      SnackBar(
        persist: false,
        duration: const Duration(seconds: 10),
        behavior: SnackBarBehavior.floating,
        dismissDirection: DismissDirection.horizontal,
        content: Text(
          'Deleted "${removed.merchant}" (₹${removed.amount.toStringAsFixed(0)})',
        ),
        action: SnackBarAction(
          label: 'UNDO',
          onPressed: () {
            _undoSnackBarTimer?.cancel();
            _upsertExpense(removed, celebrate: false);
          },
        ),
      ),
    );
    _undoSnackBarTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) controller.close();
    });
  }

  Future<void> _quickLogTemplate(QuickTemplate tpl) async {
    final expense = Expense(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      merchant: tpl.merchant,
      amount: tpl.amount,
      category: tpl.category,
      date: DateTime.now(),
      paymentMode: tpl.paymentMode,
      autoDetected: false,
      isFixed: tpl.isFixed,
    );
    await _upsertExpense(expense, celebrate: true);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    _undoSnackBarTimer?.cancel();
    messenger.clearSnackBars();
    final controller = messenger.showSnackBar(
      SnackBar(
        persist: false,
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        dismissDirection: DismissDirection.horizontal,
        content: Text(
          'Logged ${tpl.merchant} • ₹${tpl.amount.toStringAsFixed(0)} (${tpl.paymentMode})',
        ),
        action: SnackBarAction(
          label: 'UNDO',
          onPressed: () {
            _undoSnackBarTimer?.cancel();
            _deleteExpenseWithUndo(expense);
          },
        ),
      ),
    );
    _undoSnackBarTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) controller.close();
    });
  }

  Future<void> _toggleSettled(Expense e, String friend) async {
    HapticFeedback.selectionClick();
    final updatedSettled = List<String>.from(e.settled);
    final markingPaid = !updatedSettled.contains(friend);
    if (markingPaid) {
      updatedSettled.add(friend);
    } else {
      updatedSettled.remove(friend);
    }
    await _upsertExpense(e.copyWith(settled: updatedSettled), celebrate: false);
    if (markingPaid && mounted) {
      _triggerBurst(
        label: '$friend Settled!',
        color: Colors.greenAccent,
        icon: Icons.verified,
      );
    }
  }

  Future<void> _markAllPaidForFriend(String friend) async {
    HapticFeedback.heavyImpact();
    final List<Expense> modified = [];
    double settledTotal = 0;
    final nextList = _expenses.map((e) {
      if (e.splitWith.contains(friend) && !e.settled.contains(friend)) {
        settledTotal += e.perPersonShare;
        final updated = e.copyWith(settled: [...e.settled, friend]);
        modified.add(updated);
        return updated;
      }
      return e;
    }).toList();

    if (modified.isEmpty) return;
    setState(() => _expenses = nextList);
    await _saveLocal();
    for (final e in modified) {
      await _syncUpsert(e);
    }
    if (mounted) {
      _triggerBurst(
        label: 'All Settled with $friend!',
        color: Colors.greenAccent,
        icon: Icons.celebration,
      );
      if (settledTotal > 0) {
        final messenger = ScaffoldMessenger.of(context);
        _undoSnackBarTimer?.cancel();
        messenger.clearSnackBars();
        final controller = messenger.showSnackBar(
          SnackBar(
            persist: false,
            duration: const Duration(seconds: 6),
            behavior: SnackBarBehavior.floating,
            dismissDirection: DismissDirection.horizontal,
            content: Text(
              '$friend paid ₹${settledTotal.toStringAsFixed(0)} — boost this month?',
            ),
            action: SnackBarAction(
              label: '+ EXTRA',
              onPressed: () {
                _undoSnackBarTimer?.cancel();
                _addExtraFund(
                  ExtraFund(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    source: '$friend settled split',
                    amount: settledTotal,
                    date: DateTime.now(),
                    paymentMode: 'UPI',
                  ),
                );
              },
            ),
          ),
        );
        _undoSnackBarTimer = Timer(const Duration(seconds: 6), () {
          if (mounted) controller.close();
        });
      }
    }
  }

  String _buildRequestMessage({
    required String friend,
    required double amount,
    required String note,
  }) {
    final amtText = amount.toStringAsFixed(0);
    if (_userUpiId.trim().isEmpty) {
      return 'Hey $friend, your share for $note is ₹$amtText.';
    }
    final upiLink = buildUpiUri(
      upiId: _userUpiId,
      payeeName: _userUpiName.isEmpty ? 'PocketSplit' : _userUpiName,
      amount: amount,
      note: note,
    );
    return 'Hey $friend, your share for $note is ₹$amtText.\n'
        'UPI ID: $_userUpiId\n'
        'Pay directly: $upiLink';
  }

  Future<void> _sendWhatsAppRemind({
    required String friend,
    required double amount,
    required String note,
  }) async {
    final msg = _buildRequestMessage(
      friend: friend,
      amount: amount,
      note: note,
    );
    final waUri = Uri.parse(
      'https://wa.me/?text=${Uri.encodeComponent(msg)}',
    );
    final launched = await launchUrl(
      waUri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      await Clipboard.setData(ClipboardData(text: msg));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('WhatsApp unavailable — settle link copied instead'),
          ),
        );
      }
    }
  }

  Future<void> _copySettleMessage({
    required String friend,
    required double amount,
    required String note,
  }) async {
    final msg = _buildRequestMessage(
      friend: friend,
      amount: amount,
      note: note,
    );
    await Clipboard.setData(ClipboardData(text: msg));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _userUpiId.isEmpty
                ? 'Reminder copied (add your UPI ID in Settings for 1-tap link)'
                : 'UPI settle link copied for $friend',
          ),
        ),
      );
    }
  }

  Future<void> _showUpiQrDialog({
    required String friend,
    required double amount,
    required String note,
  }) async {
    HapticFeedback.lightImpact();
    String upiId = _userUpiId.trim();

    if (upiId.isEmpty) {
      final entered = await showDialog<String>(
        context: context,
        builder: (_) => const _TextPromptDialog(
          title: 'Set Your UPI ID',
          labelText: 'Your UPI ID (for receiving money)',
          hintText: 'yourname@naviaxis',
          confirmLabel: 'Save & Show QR',
        ),
      );
      if (entered == null || entered.isEmpty) return;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_upi_id', entered);
      setState(() {
        _userUpiId = entered;
        _upiIdCtrl.text = entered;
      });
      upiId = entered;
    }

    final upiUri = buildUpiUri(
      upiId: upiId,
      payeeName: _userUpiName.isEmpty ? 'PocketSplit' : _userUpiName,
      amount: amount,
      note: note,
    );

    if (!mounted) return;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'UPI QR',
      transitionDuration: const Duration(milliseconds: 280),
      transitionBuilder: (_, anim, __, child) {
        final curved = Curves.easeOutBack.transform(anim.value);
        return FadeTransition(
          opacity: anim,
          child: Transform.scale(scale: 0.85 + (0.15 * curved), child: child),
        );
      },
      pageBuilder: (ctx, _, __) {
        final muted = Theme.of(ctx).colorScheme.onSurface.withAlpha(155);
        return AlertDialog(
          title: Column(
            children: [
              Text(
                'Scan to Pay ₹${amount.toStringAsFixed(0)}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                '$friend • $note',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: QrImageView(
                  data: upiUri.toString(),
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                upiId,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(ctx).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Works with Navi, GPay, PhonePe & Paytm',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _markAllPaidForFriend(friend);
              },
              icon: const Icon(Icons.check, size: 18),
              label: const Text('Mark Paid'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openUpiAppForFriend({
    required String friend,
    required double amount,
    required String note,
  }) async {
    String? upiId = _friendUpiIds[friend];
    if (upiId == null || upiId.trim().isEmpty) {
      final entered = await showDialog<String>(
        context: context,
        builder: (_) => _TextPromptDialog(
          title: "$friend's UPI ID",
          labelText: 'Enter UPI ID (saved for 1-tap next time)',
          hintText: 'ravi@naviaxis or ravi@okaxis',
          confirmLabel: 'Open UPI',
        ),
      );
      if (entered == null || entered.isEmpty) return;
      upiId = entered;
      setState(() => _friendUpiIds[friend] = upiId!);
      await _saveFriendUpiIds();
    }

    final uri = buildUpiUri(
      upiId: upiId,
      payeeName: friend,
      amount: amount,
      note: note,
    );

    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No UPI app found on this device (works on Android APK)'),
        ),
      );
    }
  }

  Future<void> _runAiSpendingCoach(List<Expense> monthExpenses) async {
    if (_geminiKey.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add your Gemini API key in Settings to unlock AI Coach'),
        ),
      );
      return;
    }

    HapticFeedback.lightImpact();
    setState(() => _loadingCoach = true);
    try {
      final dailyList = monthExpenses.where((e) => !e.isFixed).toList();
      final fixedList = monthExpenses.where((e) => e.isFixed).toList();
      final double dailyTotal =
          dailyList.fold(0.0, (sum, e) => sum + e.amount);
      final double fixedTotal =
          fixedList.fold(0.0, (sum, e) => sum + e.amount);

      final Map<String, double> dailyCats = {};
      final Map<String, double> dailyModes = {};
      for (final e in dailyList) {
        dailyCats[e.category] = (dailyCats[e.category] ?? 0) + e.amount;
        dailyModes[e.paymentMode] = (dailyModes[e.paymentMode] ?? 0) + e.amount;
      }

      final extraForMonth = _extraFunds
          .where((x) =>
              x.date.year == _chartMonth.year &&
              x.date.month == _chartMonth.month)
          .fold(0.0, (s, x) => s + x.amount);
      final effectiveMonthBudget = _monthlyBudget + extraForMonth;

      final prompt =
          'You are a witty, practical student finance coach in India. '
          'Monthly daily-spending budget (excluding fixed bills & SIPs): ₹${effectiveMonthBudget.toStringAsFixed(0)}'
          '${extraForMonth > 0 ? " (base ₹${_monthlyBudget.toStringAsFixed(0)} + ₹${extraForMonth.toStringAsFixed(0)} extra/repayments)" : ""}. '
          'Daily variable spend: ₹${dailyTotal.toStringAsFixed(0)} across ${dailyList.length} expenses. '
          'Fixed Auto-Pay / Bills / SIPs (tracked separately, do not criticize investments): ₹${fixedTotal.toStringAsFixed(0)}. '
          'Daily categories (INR): $dailyCats. Daily payment modes (INR): $dailyModes. '
          'Give exactly 3 short, punchy bullet points (under 90 words total): '
          '1) Biggest daily spending leak, 2) Cash vs Online habit note, 3) One concrete tip to keep daily spend steady under budget.';

      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent?key=$_geminiKey',
      );
      final res = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
        }),
      );

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final text = decoded['candidates'][0]['content']['parts'][0]['text']
            .toString()
            .trim();
        setState(() => _aiCoachInsight = text);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('AI Coach error (${res.statusCode})')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('AI Coach failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingCoach = false);
    }
  }

  Future<void> _addSavingsGoalDialog() async {
    final created = await showDialog<SavingsGoal>(
      context: context,
      builder: (_) => const _AddSavingsGoalDialog(),
    );
    if (created != null) {
      HapticFeedback.mediumImpact();
      setState(() => _goals.add(created));
      await _saveGoals();
      if (mounted) {
        _triggerBurst(
          label: 'Goal "${created.title}" Added!',
          color: Theme.of(context).colorScheme.primary,
          icon: Icons.flag,
        );
      }
    }
  }

  Future<void> _stashToGoal(SavingsGoal goal, double delta) async {
    HapticFeedback.mediumImpact();
    final idx = _goals.indexWhere((g) => g.id == goal.id);
    if (idx == -1) return;
    final nextSaved = math.max(0.0, goal.saved + delta);
    setState(() => _goals[idx] = goal.copyWith(saved: nextSaved));
    await _saveGoals();
    _triggerBurst(
      label: nextSaved >= goal.target
          ? '${goal.title} Reached!'
          : '+₹${delta.toStringAsFixed(0)} Stashed!',
      color: Colors.greenAccent,
      icon: nextSaved >= goal.target ? Icons.emoji_events : Icons.savings,
    );
  }

  Future<void> _deleteGoal(String id) async {
    setState(() => _goals.removeWhere((g) => g.id == id));
    await _saveGoals();
  }

  Future<void> _copyMonthCsv() async {
    final now = DateTime.now();
    final list = _expenses
        .where((e) => e.date.year == now.year && e.date.month == now.month)
        .toList();
    final buf = StringBuffer(
      'Date,Merchant,Category,PaymentMode,Type,AmountINR,AutoDetected,SplitWith\n',
    );
    for (final e in list) {
      final safeMerch = e.merchant.replaceAll(RegExp(r'[\r\n,]+'), ' ');
      final safeSplit = e.splitWith.join(' | ');
      final type = e.isFixed ? 'Fixed/AutoPay' : 'Daily';
      buf.writeln(
        '${_fmtDate(e.date)},$safeMerch,${e.category},${e.paymentMode},$type,${e.amount.toStringAsFixed(2)},${e.autoDetected},$safeSplit',
      );
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Copied ${list.length} expenses as CSV — paste in Sheets/Excel',
          ),
        ),
      );
    }
  }

  Future<void> _copyJsonBackup() async {
    final payload = jsonEncode({
      'version': 2,
      'exported_at': DateTime.now().toIso8601String(),
      'monthly_budget': _monthlyBudget,
      'expenses': _expenses.map((e) => e.toJson()).toList(),
      'goals': _goals.map((g) => g.toJson()).toList(),
      'extra_funds': _extraFunds.map((x) => x.toJson()).toList(),
      'quick_templates': _quickTemplates.map((t) => t.toJson()).toList(),
    });
    await Clipboard.setData(ClipboardData(text: payload));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Copied full backup (${_expenses.length} expenses, ${_goals.length} goals, ${_extraFunds.length} extra)',
          ),
        ),
      );
    }
  }

  Future<void> _restoreJsonBackupDialog() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _TextPromptDialog(
        title: 'Restore JSON Backup',
        subtitle:
            'Paste a PocketSplit JSON backup below to restore your expenses, goals, extra money & quick chips.',
        labelText: 'Backup JSON',
        hintText: 'Paste JSON here...',
        confirmLabel: 'Restore',
        maxLines: 5,
      ),
    );
    if (raw == null || raw.isEmpty) return;

    try {
      final decoded = jsonDecode(raw);
      List<Expense> restoredExpenses = [];
      List<SavingsGoal>? restoredGoals;
      List<ExtraFund>? restoredExtra;
      List<QuickTemplate>? restoredTemplates;
      double? restoredBudget;

      if (decoded is List) {
        restoredExpenses = decoded
            .map((e) => Expense.fromJson(e as Map<String, dynamic>))
            .toList();
      } else if (decoded is Map<String, dynamic>) {
        if (decoded['expenses'] is List) {
          restoredExpenses = (decoded['expenses'] as List)
              .map((e) => Expense.fromJson(e as Map<String, dynamic>))
              .toList();
        }
        if (decoded['goals'] is List) {
          restoredGoals = (decoded['goals'] as List)
              .map((g) => SavingsGoal.fromJson(g as Map<String, dynamic>))
              .toList();
        }
        if (decoded['extra_funds'] is List) {
          restoredExtra = (decoded['extra_funds'] as List)
              .map((x) => ExtraFund.fromJson(x as Map<String, dynamic>))
              .toList()
            ..sort((a, b) => b.date.compareTo(a.date));
        }
        if (decoded['quick_templates'] is List) {
          restoredTemplates = (decoded['quick_templates'] as List)
              .map((t) => QuickTemplate.fromJson(t as Map<String, dynamic>))
              .toList();
        }
        if (decoded['monthly_budget'] is num) {
          restoredBudget = (decoded['monthly_budget'] as num).toDouble();
        }
      } else {
        throw const FormatException('Unsupported JSON structure');
      }

      restoredExpenses.sort((a, b) => b.date.compareTo(a.date));
      final prefs = await SharedPreferences.getInstance();
      setState(() {
        _expenses = restoredExpenses;
        if (restoredGoals != null) _goals = restoredGoals;
        if (restoredExtra != null) _extraFunds = restoredExtra;
        if (restoredTemplates != null) _quickTemplates = restoredTemplates;
        if (restoredBudget != null && restoredBudget > 0) {
          _monthlyBudget = restoredBudget;
          _budgetCtrl.text = restoredBudget.toStringAsFixed(0);
        }
      });
      await _saveLocal();
      if (restoredGoals != null) await _saveGoals();
      if (restoredExtra != null) await _saveExtraFunds();
      if (restoredTemplates != null) await _saveQuickTemplates();
      if (restoredBudget != null && restoredBudget > 0) {
        await prefs.setDouble('monthly_budget', restoredBudget);
      }

      if (mounted) {
        _triggerBurst(
          label: 'Restored ${restoredExpenses.length} items!',
          color: Colors.tealAccent,
          icon: Icons.restore,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid backup JSON: $e')),
        );
      }
    }
  }

  void _openThemeStudio() {
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ThemeStudioSheet(controller: widget.themeController),
    );
  }

  List<String> get _knownFriends {
    final Set<String> names = {};
    for (final e in _expenses) {
      for (final f in e.splitWith) {
        final clean = f.trim();
        if (clean.isNotEmpty) names.add(clean);
      }
    }
    for (final f in _friendUpiIds.keys) {
      final clean = f.trim();
      if (clean.isNotEmpty) names.add(clean);
    }
    final list = names.toList()..sort();
    return list;
  }

  void _openExpenseSheet({
    Expense? initial,
    String initialMode = 'Cash',
    bool initialFixed = false,
  }) {
    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddExpenseSheet(
        geminiKey: _geminiKey,
        initial: initial,
        initialMode: initial?.paymentMode ?? initialMode,
        initialFixed: initial?.isFixed ?? initialFixed,
        knownFriends: _knownFriends,
        onSave: (e) => _upsertExpense(e, celebrate: true),
        onDuplicateToday: initial == null
            ? null
            : () {
                final copy = Expense(
                  id: DateTime.now().millisecondsSinceEpoch.toString(),
                  merchant: initial.merchant,
                  amount: initial.amount,
                  category: initial.category,
                  date: DateTime.now(),
                  paymentMode: initial.paymentMode,
                  splitWith: List<String>.from(initial.splitWith),
                  settled: const [],
                  autoDetected: false,
                  isFixed: initial.isFixed,
                );
                _upsertExpense(copy, celebrate: true);
              },
        onDelete: initial == null ? null : () => _deleteExpenseWithUndo(initial),
      ),
    );
  }

  void _selectTab(int nextIndex) {
    if (nextIndex == _tabIndex) {
      if (nextIndex == 0 && _dashboardScrollCtrl.hasClients) {
        _dashboardScrollCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _goingRight = nextIndex > _tabIndex;
      _tabIndex = nextIndex;
    });
  }

  Future<void> _handlePullRefresh() async {
    HapticFeedback.lightImpact();
    await _reloadLocalExpenses();
    await _refreshListenerStatus();
    if (_hasSupabase) {
      await _pullFromSupabase(silent: false);
    }
  }

  List<Expense> get _thisMonthExpenses {
    final now = DateTime.now();
    return _expenses
        .where((e) => e.date.year == now.year && e.date.month == now.month)
        .toList();
  }

  List<Expense> get _thisMonthDailyExpenses =>
      _thisMonthExpenses.where((e) => !e.isFixed).toList();

  double get _thisMonthDailyTotal =>
      _thisMonthDailyExpenses.fold(0.0, (sum, e) => sum + e.amount);

  double get _todayDailyTotal {
    final now = DateTime.now();
    return _thisMonthDailyExpenses
        .where((e) => e.date.day == now.day)
        .fold(0.0, (sum, e) => sum + e.amount);
  }

  String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

  String _fmtDateGroup(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(d.year, d.month, d.day);
    final diff = today.difference(target).inDays;
    if (diff == 0) return 'TODAY';
    if (diff == 1) return 'YESTERDAY';
    final yr = d.year == now.year ? '' : ' ${d.year}';
    return '${d.day} ${kMonthNames[d.month - 1].toUpperCase()}$yr';
  }

  double get _thisMonthFixedTotal => _thisMonthExpenses
      .where((e) => e.isFixed)
      .fold(0.0, (sum, e) => sum + e.amount);

  List<ExtraFund> get _thisMonthExtraFunds {
    final now = DateTime.now();
    return _extraFunds
        .where((x) => x.date.year == now.year && x.date.month == now.month)
        .toList();
  }

  double get _thisMonthExtraTotal =>
      _thisMonthExtraFunds.fold(0.0, (sum, x) => sum + x.amount);

  double get _effectiveMonthlyBudget => _monthlyBudget + _thisMonthExtraTotal;

  double get _safePerDay {
    final now = DateTime.now();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final daysLeft = math.max(1, daysInMonth - now.day + 1);
    return math.max(
      0.0,
      (_effectiveMonthlyBudget - _thisMonthDailyTotal) / daysLeft,
    );
  }

  void _shiftChartMonth(int delta) {
    HapticFeedback.selectionClick();
    setState(() {
      _chartMonth = DateTime(_chartMonth.year, _chartMonth.month + delta);
      _aiCoachInsight = null;
    });
  }

  String _fmtDate(DateTime d) => '${d.day}/${d.month}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).extension<PocketThemeStyle>()!;
    final scheme = Theme.of(context).colorScheme;
    Widget activePage;
    switch (_tabIndex) {
      case 1:
        activePage = _buildChartsTab(style);
        break;
      case 2:
        activePage = _buildSplitsTab(style);
        break;
      case 3:
        activePage = _buildSettingsTab(style);
        break;
      default:
        activePage = _buildDashboard(style);
    }

    return Stack(
      children: [
        AmbientGlowBackground(
          primary: scheme.primary,
          accent: scheme.secondary,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            extendBody: true,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'PocketSplit',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 8),
                  PulseBadge(
                    child: BouncyTap(
                      child: GestureDetector(
                        onTap: _openThemeStudio,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withAlpha(36),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: scheme.primary.withAlpha(110),
                            ),
                          ),
                          child: Text(
                            style.themeTitle,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                BouncyTap(
                  child: IconButton(
                    icon: const Icon(Icons.palette_outlined),
                    tooltip: 'Theme Studio',
                    onPressed: _openThemeStudio,
                  ),
                ),
                if (_hasSupabase)
                  BouncyTap(
                    child: IconButton(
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
                  ),
              ],
            ),
            body: DirectionalTabTransition(
              index: _tabIndex,
              goingRight: _goingRight,
              child: activePage,
            ),
            floatingActionButton: _tabIndex == 3
                ? null
                : PulsingFabWrapper(
                    glowColor: scheme.primary,
                    radius: style.cardRadius,
                    child: FloatingActionButton.extended(
                      elevation: 0,
                      onPressed: () => _openExpenseSheet(initialMode: 'Cash'),
                      icon: const Icon(Icons.add),
                      label: const Text(
                        'Log Spend',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
            bottomNavigationBar: FloatingGlassNavBar(
              currentIndex: _tabIndex,
              onTap: _selectTab,
              items: kNavItems,
              borderColor: style.cardBorderColor,
              radius: style.cardRadius,
            ),
          ),
        ),
        CelebrationBurstLayer(event: _burstEvent),
      ],
    );
  }

  Widget _buildAutoDetectBanner() {
    final active = _listenerRunning && _listenerHasPermission;
    return BouncyTap(
      scaleFactor: 0.98,
      child: Card(
        child: ListTile(
          dense: true,
          leading: LiveRadarDot(active: active),
          title: Text(
            active ? 'Auto-Detect Payments: ON' : 'Auto-Detect Payments: OFF',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          subtitle: Text(
            active
                ? 'Live watching Navi, UPI & auto-separating SIP/Bills'
                : 'Tap switch for automatic UPI alerts (Cash is manual)',
            style: const TextStyle(fontSize: 11),
          ),
          trailing: Switch(
            value: active,
            onChanged: (_) => _toggleAutoDetect(),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard(PocketThemeStyle style) {
    final dailyList = _thisMonthDailyExpenses;
    final dailySpent = _thisMonthDailyTotal;
    final fixedSpent = _thisMonthFixedTotal;
    final extraAdded = _thisMonthExtraTotal;
    final effectiveBudget = _effectiveMonthlyBudget;
    final ratio = effectiveBudget > 0 ? (dailySpent / effectiveBudget) : 0.0;
    final cashSpent = dailyList
        .where((e) => e.paymentMode == 'Cash')
        .fold(0.0, (s, e) => s + e.amount);
    final onlineSpent = dailySpent - cashSpent;
    final isLightPrimary =
        Theme.of(context).colorScheme.primary.computeLuminance() > 0.62;
    final onHero = isLightPrimary ? Colors.black87 : Colors.white;
    final cardBorderRadius = BorderRadius.circular(style.cardRadius);

    return BouncyTap(
      scaleFactor: 0.98,
      child: ShimmerSweepOverlay(
        borderRadius: cardBorderRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            gradient: style.heroGradient,
            borderRadius: cardBorderRadius,
            boxShadow: [
              BoxShadow(
                color: style.glowColor,
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'DAILY SPEND (THIS MONTH)',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w700,
                      color: onHero.withAlpha(200),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withAlpha(isLightPrimary ? 24 : 75),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: _safePerDay),
                      duration: const Duration(milliseconds: 550),
                      curve: Curves.easeOutCubic,
                      builder: (_, safeVal, __) => Text(
                        ratio >= 1.0
                            ? 'Over by ₹${(dailySpent - effectiveBudget).toStringAsFixed(0)}'
                            : 'Safe: ₹${safeVal.toStringAsFixed(0)}/day',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: ratio >= 1.0 ? Colors.red.shade200 : (ratio >= 0.85 ? Colors.amber.shade200 : onHero),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: dailySpent),
                    duration: const Duration(milliseconds: 520),
                    curve: Curves.easeOutCubic,
                    builder: (_, val, __) => Text(
                      '₹${val.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        color: onHero,
                      ),
                    ),
                  ),
                  Text(
                    'Today ₹${_todayDailyTotal.toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: onHero.withAlpha(215),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: ratio.clamp(0.0, 1.0)),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                builder: (_, val, __) => ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: val,
                    minHeight: 8,
                    backgroundColor: onHero.withAlpha(55),
                    color: ratio >= 1.0 ? Colors.red.shade300 : (ratio >= 0.85 ? Colors.amber.shade300 : onHero),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Cash ₹${cashSpent.toStringAsFixed(0)}  •  Online ₹${onlineSpent.toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: onHero.withAlpha(220),
                    ),
                  ),
                  GestureDetector(
                    onTap: _openExtraFundsSheet,
                    child: Text(
                      extraAdded > 0
                          ? 'Budget ₹${_monthlyBudget.toStringAsFixed(0)} + ₹${extraAdded.toStringAsFixed(0)}'
                          : 'Budget ₹${_monthlyBudget.toStringAsFixed(0)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: extraAdded > 0 ? FontWeight.w700 : FontWeight.normal,
                        color: onHero.withAlpha(220),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _modeFilter = _modeFilter == 'Fixed' ? 'All' : 'Fixed';
                  });
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(isLightPrimary ? 18 : 55),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.autorenew,
                            size: 14,
                            color: onHero.withAlpha(215),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Fixed / Auto-Pay & SIPs (Tap to filter)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: onHero.withAlpha(215),
                            ),
                          ),
                        ],
                      ),
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: fixedSpent),
                        duration: const Duration(milliseconds: 550),
                        curve: Curves.easeOutCubic,
                        builder: (_, fVal, __) => Text(
                          '₹${fVal.toStringAsFixed(0)}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: onHero,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubtleActionPill({
    required IconData icon,
    required String label,
    required Color iconColor,
    required PocketThemeStyle style,
    required VoidCallback onTap,
  }) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final pillRadius = math.min(style.cardRadius, 12.0);
    return BouncyTap(
      scaleFactor: 0.94,
      child: Material(
        color: onSurface.withAlpha(10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(pillRadius),
          side: BorderSide(color: style.cardBorderColor, width: 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(pillRadius),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 14, color: iconColor.withAlpha(215)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: onSurface.withAlpha(205),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDashboard(PocketThemeStyle style) {
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(155);
    final query = _searchQuery.trim().toLowerCase();
    final filtered = _expenses.where((e) {
      final matchesMode = _modeFilter == 'All' ||
          (_modeFilter == 'Daily'
              ? !e.isFixed
              : _modeFilter == 'Fixed'
                  ? e.isFixed
                  : _modeFilter == 'Auto'
                      ? e.autoDetected
                      : e.paymentMode == _modeFilter);
      final matchesText = query.isEmpty ||
          e.merchant.toLowerCase().contains(query) ||
          e.category.toLowerCase().contains(query) ||
          e.paymentMode.toLowerCase().contains(query) ||
          (e.isFixed && 'fixed sip autopay'.contains(query));
      return matchesMode && matchesText;
    }).toList();

    // Pre-compute daily totals for sleek date-group headers
    final Map<String, double> dayTotals = {};
    for (final e in filtered) {
      final k = _dayKey(e.date);
      dayTotals[k] = (dayTotals[k] ?? 0) + e.amount;
    }

    final headerBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StaggeredEntrance(child: _buildHeroCard(style)),
        const SizedBox(height: 10),
        StaggeredEntrance(
          delay: const Duration(milliseconds: 50),
          child: _buildAutoDetectBanner(),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.only(left: 2, right: 2, bottom: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '1-Tap Quick Log',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: muted,
                  letterSpacing: 0.3,
                ),
              ),
              GestureDetector(
                onTap: _openQuickTemplatesManager,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune, size: 13, color: muted),
                    const SizedBox(width: 4),
                    Text(
                      'Edit',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _quickTemplates.isEmpty
                ? [
                    BouncyTap(
                      scaleFactor: 0.92,
                      child: ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.add, size: 15),
                        label: const Text(
                          'Add Quick Chip',
                          style: TextStyle(fontSize: 12),
                        ),
                        onPressed: _openQuickTemplatesManager,
                      ),
                    ),
                  ]
                : _quickTemplates.map((tpl) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: BouncyTap(
                        scaleFactor: 0.90,
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: Icon(
                            paymentModeIcon(tpl.paymentMode),
                            size: 15,
                            color: paymentModeColor(tpl.paymentMode),
                          ),
                          label: Text(
                            tpl.label,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () => _quickLogTemplate(tpl),
                        ),
                      ),
                    );
                  }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildSubtleActionPill(
                icon: Icons.add_card,
                label: 'Extra Money',
                iconColor: Colors.greenAccent,
                style: style,
                onTap: _openExtraFundsSheet,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _buildSubtleActionPill(
                icon: Icons.autorenew,
                label: 'Fixed / SIP',
                iconColor: const Color(0xFFB388FF),
                style: style,
                onTap: () => _openExpenseSheet(
                  initialMode: 'UPI',
                  initialFixed: true,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _buildSubtleActionPill(
                icon: Icons.add_circle_outline,
                label: 'Online',
                iconColor: const Color(0xFF26C6DA),
                style: style,
                onTap: () => _openExpenseSheet(initialMode: 'UPI'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _searchQuery = v),
          decoration: InputDecoration(
            hintText: 'Search merchant, SIP, cash, category...',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _searchQuery.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                  ),
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(style.cardRadius),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['All', 'Daily', 'Fixed', 'Cash', 'UPI', 'Card', 'Auto']
                .map((mode) {
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: BouncyTap(
                  scaleFactor: 0.92,
                  child: ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(mode),
                    selected: _modeFilter == mode,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _modeFilter = mode);
                    },
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Transactions (${filtered.length})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            Text(
              'Tap to edit / split',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ],
        ),
        const SizedBox(height: 6),
      ],
    );

    return RefreshIndicator(
      onRefresh: _handlePullRefresh,
      child: CustomScrollView(
        controller: _dashboardScrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            sliver: SliverToBoxAdapter(child: headerBlock),
          ),
          if (filtered.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 28, 16, 112),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    Text(
                      _expenses.isEmpty
                          ? 'No expenses yet.\nTap a quick chip above or "Log Spend" for Cash & missed UPI.'
                          : 'No transactions match your current filter.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted),
                    ),
                    if (_expenses.isNotEmpty &&
                        (_modeFilter != 'All' || _searchQuery.isNotEmpty)) ...[
                      const SizedBox(height: 10),
                      TextButton.icon(
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {
                            _searchQuery = '';
                            _modeFilter = 'All';
                          });
                        },
                        icon: const Icon(Icons.filter_alt_off, size: 16),
                        label: const Text('Clear Filters'),
                      ),
                    ],
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 112),
              sliver: SliverList.builder(
                itemCount: filtered.length,
                itemBuilder: (context, idx) {
                  final e = filtered[idx];
                  final currKey = _dayKey(e.date);
                  final showHeader =
                      idx == 0 || _dayKey(filtered[idx - 1].date) != currKey;
                  final dayTotal = dayTotals[currKey] ?? 0;

                  return Column(
                    key: ValueKey('row_${e.id}'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showHeader)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            4,
                            idx == 0 ? 4 : 10,
                            4,
                            6,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _fmtDateGroup(e.date),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.7,
                                  color: muted,
                                ),
                              ),
                              Text(
                                '₹${dayTotal.toStringAsFixed(0)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      Dismissible(
                        key: ValueKey(e.id),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: Colors.redAccent,
                            borderRadius:
                                BorderRadius.circular(style.cardRadius),
                          ),
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          child: const Icon(Icons.delete, color: Colors.white),
                        ),
                        onDismissed: (_) => _deleteExpenseWithUndo(e),
                        child: BouncyTap(
                          scaleFactor: 0.97,
                          child: Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              onTap: () => _openExpenseSheet(initial: e),
                              leading: CircleAvatar(
                                backgroundColor:
                                    categoryColor(e.category).withAlpha(42),
                                child: Icon(
                                  categoryIcon(e.category),
                                  color: categoryColor(e.category),
                                ),
                              ),
                              title: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      e.merchant,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _ModeBadge(
                                    label:
                                        e.autoDetected ? 'Auto' : e.paymentMode,
                                    color: e.autoDetected
                                        ? Colors.tealAccent
                                        : paymentModeColor(e.paymentMode),
                                  ),
                                  if (e.isFixed) ...[
                                    const SizedBox(width: 4),
                                    const _ModeBadge(
                                      label: 'Fixed',
                                      color: Color(0xFFB388FF),
                                    ),
                                  ],
                                ],
                              ),
                              subtitle: Text(
                                e.splitWith.isEmpty
                                    ? '${e.category} • ${_fmtDate(e.date)}'
                                    : '${e.category} • Split ${e.splitWith.length + 1} ways (₹${e.perPersonShare.toStringAsFixed(0)} each)',
                                style: const TextStyle(fontSize: 12),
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
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChartsTab(PocketThemeStyle style) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final muted = onSurface.withAlpha(155);
    final trackColor = onSurface.withAlpha(24);
    final primary = Theme.of(context).colorScheme.primary;

    final allMonthExpenses = _expenses
        .where(
          (e) =>
              e.date.year == _chartMonth.year &&
              e.date.month == _chartMonth.month,
        )
        .toList();

    final dailyMonthTotal = allMonthExpenses
        .where((e) => !e.isFixed)
        .fold(0.0, (s, e) => s + e.amount);
    final fixedMonthTotal = allMonthExpenses
        .where((e) => e.isFixed)
        .fold(0.0, (s, e) => s + e.amount);

    final scopedExpenses = _chartScope == 'Daily'
        ? allMonthExpenses.where((e) => !e.isFixed).toList()
        : (_chartScope == 'Fixed'
            ? allMonthExpenses.where((e) => e.isFixed).toList()
            : allMonthExpenses);

    final double scopedTotal =
        scopedExpenses.fold(0.0, (sum, e) => sum + e.amount);

    final Map<String, double> byCategory = {};
    final Map<String, double> byMode = {'Cash': 0, 'UPI': 0, 'Card': 0};
    final List<double> weeklyTotals = [0, 0, 0, 0];

    for (final e in scopedExpenses) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amount;
      byMode[e.paymentMode] = (byMode[e.paymentMode] ?? 0) + e.amount;
      final weekIdx = ((e.date.day - 1) ~/ 7).clamp(0, 3);
      weeklyTotals[weekIdx] += e.amount;
    }

    final sortedCategories = byCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maxWeek = weeklyTotals.reduce(math.max);
    final prevMonth = DateTime(_chartMonth.year, _chartMonth.month - 1);
    final prevMonthExpenses = _expenses
        .where((e) =>
            e.date.year == prevMonth.year && e.date.month == prevMonth.month)
        .where((e) => _chartScope == 'Daily'
            ? !e.isFixed
            : (_chartScope == 'Fixed' ? e.isFixed : true))
        .fold(0.0, (s, e) => s + e.amount);
    final double? momDeltaPct = prevMonthExpenses > 0
        ? ((scopedTotal - prevMonthExpenses) / prevMonthExpenses) * 100
        : null;
    final prevMonthName = kMonthNames[prevMonth.month - 1];

    final monthLabel =
        '${kMonthNames[_chartMonth.month - 1]} ${_chartMonth.year}';

    final now = DateTime.now();
    final isCurrentChartMonth =
        _chartMonth.year == now.year && _chartMonth.month == now.month;
    final daysElapsed = isCurrentChartMonth
        ? math.max(1, now.day)
        : DateTime(_chartMonth.year, _chartMonth.month + 1, 0).day;
    final double avgPerDay = scopedTotal / daysElapsed;
    Expense? biggestExpense;
    final Map<String, double> byMerchant = {};
    for (final e in scopedExpenses) {
      if (biggestExpense == null || e.amount > biggestExpense.amount) {
        biggestExpense = e;
      }
      byMerchant[e.merchant] = (byMerchant[e.merchant] ?? 0) + e.amount;
    }
    String topMerchant = '-';
    if (byMerchant.isNotEmpty) {
      final sortedMerch = byMerchant.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      topMerchant = sortedMerch.first.key;
    }
    final currentWeekIdx = isCurrentChartMonth ? ((now.day - 1) ~/ 7).clamp(0, 3) : -1;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                BouncyTap(
                  child: IconButton(
                    onPressed: () => _shiftChartMonth(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  child: Column(
                    key: ValueKey(monthLabel),
                    children: [
                      Text(
                        monthLabel,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Daily ₹${dailyMonthTotal.toStringAsFixed(0)}  •  Fixed ₹${fixedMonthTotal.toStringAsFixed(0)}',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                      if (momDeltaPct != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          momDeltaPct <= 0
                              ? '↓ ${momDeltaPct.abs().toStringAsFixed(0)}% less than $prevMonthName'
                              : '↑ ${momDeltaPct.toStringAsFixed(0)}% more than $prevMonthName',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: momDeltaPct <= 0
                                ? Colors.greenAccent
                                : Colors.amberAccent,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                BouncyTap(
                  child: IconButton(
                    onPressed: () => _shiftChartMonth(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: BouncyTap(
                scaleFactor: 0.93,
                child: ChoiceChip(
                  label: const Center(child: Text('Daily Spend')),
                  selected: _chartScope == 'Daily',
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _chartScope = 'Daily');
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: BouncyTap(
                scaleFactor: 0.93,
                child: ChoiceChip(
                  label: const Center(child: Text('Fixed & SIP')),
                  selected: _chartScope == 'Fixed',
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _chartScope = 'Fixed');
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: BouncyTap(
                scaleFactor: 0.93,
                child: ChoiceChip(
                  label: const Center(child: Text('All')),
                  selected: _chartScope == 'All',
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _chartScope = 'All');
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (scopedExpenses.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: Text(
                  'No $_chartScope expenses logged for $monthLabel.',
                  style: TextStyle(color: muted),
                ),
              ),
            ),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: _StatMiniCard(
                  label: 'Daily Avg',
                  value: '₹${avgPerDay.toStringAsFixed(0)}',
                  icon: Icons.speed,
                  color: primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatMiniCard(
                  label: 'Biggest',
                  value: biggestExpense == null
                      ? '-'
                      : '₹${biggestExpense.amount.toStringAsFixed(0)}',
                  icon: Icons.trending_up,
                  color: const Color(0xFFFF7043),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatMiniCard(
                  label: 'Top Spot',
                  value: topMerchant,
                  icon: Icons.storefront,
                  color: const Color(0xFF42A5F5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '$_chartScope Breakdown',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TweenAnimationBuilder<double>(
                    key: ValueKey('donut_${monthLabel}_$_chartScope'),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 750),
                    curve: Curves.easeOutCubic,
                    builder: (_, progress, __) => SizedBox(
                      height: 190,
                      width: 190,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          RepaintBoundary(
                            child: CustomPaint(
                              size: const Size(190, 190),
                              painter: DonutChartPainter(
                                totals: byCategory,
                                trackColor: trackColor,
                                progress: progress,
                              ),
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '₹${(scopedTotal * progress).toStringAsFixed(0)}',
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                _chartScope == 'Fixed'
                                    ? 'Fixed & SIPs'
                                    : (_chartScope == 'Daily'
                                        ? 'Daily Spend'
                                        : 'Total Spent'),
                                style: TextStyle(fontSize: 12, color: muted),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  ...sortedCategories.map((entry) {
                    final share =
                        scopedTotal > 0 ? (entry.value / scopedTotal) : 0.0;
                    final color = categoryColor(entry.key);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Icon(
                                categoryIcon(entry.key),
                                size: 16,
                                color: color,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  entry.key,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              Text(
                                '₹${entry.value.toStringAsFixed(0)}  (${(share * 100).toStringAsFixed(0)}%)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.0, end: share.clamp(0.0, 1.0)),
                            duration: const Duration(milliseconds: 650),
                            curve: Curves.easeOutCubic,
                            builder: (_, val, __) => LinearProgressIndicator(
                              value: val,
                              color: color,
                              backgroundColor: trackColor,
                              minHeight: 7,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Cash vs Online Split',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  ...kPaymentModes.map((mode) {
                    final val = byMode[mode] ?? 0;
                    final pct = scopedTotal > 0 ? (val / scopedTotal) : 0.0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Icon(
                            paymentModeIcon(mode),
                            size: 16,
                            color: paymentModeColor(mode),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(width: 48, child: Text(mode)),
                          Expanded(
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0.0, end: pct.clamp(0.0, 1.0)),
                              duration: const Duration(milliseconds: 600),
                              curve: Curves.easeOutCubic,
                              builder: (_, v, __) => LinearProgressIndicator(
                                value: v,
                                color: paymentModeColor(mode),
                                backgroundColor: trackColor,
                                minHeight: 8,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '₹${val.toStringAsFixed(0)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Weekly Pace ($_chartScope)',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TweenAnimationBuilder<double>(
                    key: ValueKey('bars_${monthLabel}_$_chartScope'),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 700),
                    curve: Curves.easeOutBack,
                    builder: (_, t, __) => SizedBox(
                      height: 140,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: List.generate(4, (i) {
                          final val = weeklyTotals[i];
                          final barHeight = maxWeek > 0
                              ? (val / maxWeek) * 86 * t.clamp(0.0, 1.08)
                              : 0.0;
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                val > 0 ? '₹${val.toStringAsFixed(0)}' : '',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: onSurface.withAlpha(200),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 36,
                                height: math.max(6, barHeight),
                                decoration: BoxDecoration(
                                  color: val > 0
                                      ? (i == currentWeekIdx
                                          ? primary
                                          : primary.withAlpha(175))
                                      : trackColor,
                                  borderRadius: BorderRadius.circular(
                                    math.min(style.cardRadius, 10),
                                  ),
                                  border: i == currentWeekIdx
                                      ? Border.all(
                                          color: Colors.white.withAlpha(140),
                                          width: 1.2,
                                        )
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                i == currentWeekIdx
                                    ? 'Wk ${i + 1} •'
                                    : 'Wk ${i + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: i == currentWeekIdx
                                      ? FontWeight.w700
                                      : FontWeight.normal,
                                  color: i == currentWeekIdx ? primary : muted,
                                ),
                              ),
                            ],
                          );
                        }),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (allMonthExpenses.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.auto_awesome, size: 18),
                          SizedBox(width: 8),
                          Text(
                            'AI Spending Coach',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      BouncyTap(
                        child: FilledButton.tonal(
                          onPressed: _loadingCoach
                              ? null
                              : () => _runAiSpendingCoach(allMonthExpenses),
                          child:
                              Text(_loadingCoach ? 'Analyzing...' : 'Analyze'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    child: _loadingCoach
                        ? const LinearProgressIndicator()
                        : (_aiCoachInsight != null
                            ? Text(
                                _aiCoachInsight!,
                                style: const TextStyle(height: 1.45),
                              )
                            : Text(
                                'Tap Analyze for a 3-point Gemini breakdown focused on your daily spending leaks (with SIPs & fixed bills kept separate).',
                                style: TextStyle(fontSize: 12, color: muted),
                              )),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Savings Goals',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    BouncyTap(
                      child: TextButton.icon(
                        onPressed: _addSavingsGoalDialog,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add Goal'),
                      ),
                    ),
                  ],
                ),
                if (_goals.isEmpty)
                  Text(
                    'Track personal targets (headphones, trips, exam fees) and stash ₹100/₹500 at a time.',
                    style: TextStyle(fontSize: 12, color: muted),
                  )
                else
                  ..._goals.map((g) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  g.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                '₹${g.saved.toStringAsFixed(0)} / ₹${g.target.toStringAsFixed(0)}',
                                style: TextStyle(
                                  color: primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close, size: 16),
                                onPressed: () => _deleteGoal(g.id),
                              ),
                            ],
                          ),
                          TweenAnimationBuilder<double>(
                            tween: Tween(end: g.progress),
                            duration: const Duration(milliseconds: 500),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, __) => LinearProgressIndicator(
                              value: v,
                              minHeight: 8,
                              backgroundColor: trackColor,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              BouncyTap(
                                scaleFactor: 0.90,
                                child: ActionChip(
                                  label: const Text('+₹100'),
                                  onPressed: () => _stashToGoal(g, 100),
                                ),
                              ),
                              const SizedBox(width: 8),
                              BouncyTap(
                                scaleFactor: 0.90,
                                child: ActionChip(
                                  label: const Text('+₹500'),
                                  onPressed: () => _stashToGoal(g, 500),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSplitsTab(PocketThemeStyle style) {
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(155);
    final splits = _expenses.where((e) => e.splitWith.isNotEmpty).toList();
    double totalOwed = 0;
    final Map<String, double> owedByFriend = {};
    final Map<String, List<String>> notesByFriend = {};

    for (final e in splits) {
      for (final f in e.splitWith) {
        if (!e.settled.contains(f)) {
          totalOwed += e.perPersonShare;
          owedByFriend[f] = (owedByFriend[f] ?? 0) + e.perPersonShare;
          notesByFriend.putIfAbsent(f, () => []).add(e.merchant);
        }
      }
    }

    final primary = Theme.of(context).colorScheme.primary;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Total Owed to You'),
                const SizedBox(height: 4),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: totalOwed),
                  duration: const Duration(milliseconds: 550),
                  curve: Curves.easeOutCubic,
                  builder: (_, val, __) => Text(
                    '₹${val.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: primary,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _userUpiId.isEmpty
                      ? 'Tip: Add your UPI ID in Settings for instant QR & 1-tap settle links.'
                      : 'UPI Settle ID: $_userUpiId',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        if (owedByFriend.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            '1-Tap Settle by Friend',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          ...owedByFriend.entries.map((entry) {
            final friend = entry.key;
            final amt = entry.value;
            final items = notesByFriend[friend] ?? const [];
            final note = items.take(2).join(', ') +
                (items.length > 2 ? ' +${items.length - 2} more' : '');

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
                          friend,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Owes ₹${amt.toStringAsFixed(0)}',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      note,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        BouncyTap(
                          child: FilledButton.icon(
                            onPressed: () => _showUpiQrDialog(
                              friend: friend,
                              amount: amt,
                              note: note,
                            ),
                            icon: const Icon(Icons.qr_code_2, size: 18),
                            label: const Text('Show QR'),
                          ),
                        ),
                        BouncyTap(
                          child: FilledButton.tonalIcon(
                            onPressed: () => _sendWhatsAppRemind(
                              friend: friend,
                              amount: amt,
                              note: note,
                            ),
                            icon: const Icon(Icons.send, size: 16),
                            label: const Text('WhatsApp'),
                          ),
                        ),
                        BouncyTap(
                          child: OutlinedButton.icon(
                            onPressed: () => _openUpiAppForFriend(
                              friend: friend,
                              amount: amt,
                              note: note,
                            ),
                            icon: const Icon(Icons.currency_rupee, size: 16),
                            label: const Text('Pay UPI'),
                          ),
                        ),
                        BouncyTap(
                          child: IconButton.outlined(
                            tooltip: 'Copy UPI settle link',
                            onPressed: () => _copySettleMessage(
                              friend: friend,
                              amount: amt,
                              note: note,
                            ),
                            icon: const Icon(Icons.copy, size: 18),
                          ),
                        ),
                        BouncyTap(
                          child: TextButton(
                            onPressed: () => _markAllPaidForFriend(friend),
                            child: const Text('Mark Paid'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
        const SizedBox(height: 16),
        const Text(
          'Shared Bills',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (splits.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 32),
            child: Center(
              child: Text(
                'No shared expenses yet.\nTap any expense on the first tab to split it with friends.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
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
                          style: TextStyle(color: primary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: e.splitWith.map((friend) {
                        final isPaid = e.settled.contains(friend);
                        return BouncyTap(
                          scaleFactor: 0.92,
                          child: FilterChip(
                            selected: isPaid,
                            label: Text(isPaid ? '$friend (Paid)' : friend),
                            onSelected: (_) => _toggleSettled(e, friend),
                          ),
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

  Widget _buildSettingsTab(PocketThemeStyle style) {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
      children: [
        BouncyTap(
          scaleFactor: 0.97,
          child: Card(
            child: ListTile(
              leading: Icon(
                Icons.palette,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text(
                'Theme Studio',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                'Active: ${style.themeTitle} (7 presets + Custom DIY Maker)',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openThemeStudio,
            ),
          ),
        ),
        const SizedBox(height: 10),
        BouncyTap(
          scaleFactor: 0.97,
          child: Card(
            child: ListTile(
              leading: Icon(
                Icons.bolt,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text(
                '1-Tap Quick Log Templates',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${_quickTemplates.length} custom chips — add, edit, reorder or reset',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openQuickTemplatesManager,
            ),
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'Budget & UPI Settle Profile',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _budgetCtrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Monthly Daily-Spend Budget (₹, excludes Fixed & SIP)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _upiIdCtrl,
          decoration: const InputDecoration(
            labelText: 'Your UPI ID (for QR & 1-tap settle links)',
            hintText: 'e.g. yourname@naviaxis',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _upiNameCtrl,
          decoration: const InputDecoration(
            labelText: 'Your Display Name (shown in UPI app)',
            border: OutlineInputBorder(),
          ),
        ),
        const Divider(height: 30),
        const Text(
          'AI & Cloud Sync',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _geminiCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Gemini API Key (AI receipts, SMS & Coach)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _supaUrlCtrl,
          decoration: const InputDecoration(
            labelText: 'Supabase Project URL (optional cloud sync)',
            hintText: 'https://xxxx.supabase.co',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _supaKeyCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Supabase Anon / Publishable Key (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        BouncyTap(
          child: FilledButton.icon(
            onPressed: _saveSettings,
            icon: const Icon(Icons.save),
            label: const Text('Save Settings'),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: BouncyTap(
                child: OutlinedButton.icon(
                  onPressed: _syncing ? null : () => _pullFromSupabase(),
                  icon: const Icon(Icons.cloud_sync, size: 18),
                  label: const Text('Sync Supabase'),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: BouncyTap(
                child: OutlinedButton.icon(
                  onPressed: _copySupabaseSql,
                  icon: const Icon(Icons.code, size: 18),
                  label: const Text('Copy SQL'),
                ),
              ),
            ),
          ],
        ),
        const Divider(height: 30),
        const Text(
          'Data & Export',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: BouncyTap(
                child: OutlinedButton.icon(
                  onPressed: _copyMonthCsv,
                  icon: const Icon(Icons.table_chart_outlined, size: 18),
                  label: const Text('Copy CSV'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: BouncyTap(
                child: OutlinedButton.icon(
                  onPressed: _copyJsonBackup,
                  icon: const Icon(Icons.backup_outlined, size: 18),
                  label: const Text('Copy JSON'),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        BouncyTap(
          child: OutlinedButton.icon(
            onPressed: _restoreJsonBackupDialog,
            icon: const Icon(Icons.restore, size: 18),
            label: const Text('Restore from JSON Backup'),
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: Text(
            'PocketSplit v4.0.0 Final • Pull down on Expenses to refresh',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurface.withAlpha(110),
            ),
          ),
        ),
      ],
    );
  }
}

class _ModeBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _ModeBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(38),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _AddExpenseSheet extends StatefulWidget {
  final String geminiKey;
  final Expense? initial;
  final String initialMode;
  final bool initialFixed;
  final List<String> knownFriends;
  final Future<void> Function(Expense) onSave;
  final VoidCallback? onDuplicateToday;
  final VoidCallback? onDelete;

  const _AddExpenseSheet({
    required this.geminiKey,
    required this.onSave,
    this.initial,
    this.initialMode = 'Cash',
    this.initialFixed = false,
    this.knownFriends = const [],
    this.onDuplicateToday,
    this.onDelete,
  });

  @override
  State<_AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends State<_AddExpenseSheet> {
  final _smsCtrl = TextEditingController();
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _friendsCtrl;
  late String _category;
  late String _paymentMode;
  late DateTime _selectedDate;
  late bool _isFixed;
  double _liveAmount = 0;
  bool _loadingAi = false;

  @override
  void initState() {
    super.initState();
    final e = widget.initial;
    _merchantCtrl = TextEditingController(text: e?.merchant ?? '');
    _amountCtrl = TextEditingController(
      text: e == null
          ? ''
          : (e.amount % 1 == 0
              ? e.amount.toStringAsFixed(0)
              : e.amount.toStringAsFixed(2)),
    );
    _liveAmount = e?.amount ?? 0;
    _amountCtrl.addListener(_onAmountChanged);
    _friendsCtrl = TextEditingController(
      text: e == null ? '' : e.splitWith.join(', '),
    );
    _isFixed = e?.isFixed ?? widget.initialFixed;
    _category = e?.category ?? (_isFixed ? 'Hostel & Bills' : 'Food');
    _paymentMode = e?.paymentMode ?? widget.initialMode;
    _selectedDate = e?.date ?? DateTime.now();
  }

  void _onAmountChanged() {
    final parsed =
        double.tryParse(_amountCtrl.text.replaceAll(',', '').trim()) ?? 0;
    if (parsed != _liveAmount) {
      setState(() => _liveAmount = parsed);
    }
  }

  @override
  void dispose() {
    _amountCtrl.removeListener(_onAmountChanged);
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
        _isFixed = parsed.isFixed;
      } else {
        final amtMatch = RegExp(
          r'(?:rs\.?|inr|₹)\s*([0-9,]+(?:\.[0-9]{1,2})?)',
          caseSensitive: false,
        ).firstMatch(text);
        if (amtMatch != null) {
          _amountCtrl.text = amtMatch.group(1)!.replaceAll(',', '');
        }
        _category = guessCategory(text);
        _isFixed = isFixedPaymentText(text) || _category == 'Investments & SIP';
      }
      if (_paymentMode == 'Cash') _paymentMode = 'UPI';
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
      final List<dynamic> parts = [
        {
          'text':
              'Extract expense details from this ${imageBytes != null ? "receipt image" : "UPI/bank SMS"}. '
                  'Return ONLY valid JSON with keys: '
                  '"amount" (number in INR), "merchant" (short string), '
                  '"category" (must be one of: Food, Hostel & Bills, Travel, Shopping, Investments & SIP, Other), '
                  '"is_fixed" (boolean: true if recurring monthly bill, internet/fiber, postpaid, hostel/rent, EMI, subscription, or mutual fund/SIP).'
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
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent?key=${widget.geminiKey}',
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
          if (parsed['is_fixed'] is bool) {
            _isFixed = parsed['is_fixed'] as bool;
          } else if (_category == 'Investments & SIP') {
            _isFixed = true;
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

  Future<void> _pickCustomDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (picked != null) {
      setState(() {
        _selectedDate = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _selectedDate.hour,
          _selectedDate.minute,
        );
      });
    }
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  List<String> get _selectedFriends => _friendsCtrl.text
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  void _toggleKnownFriend(String name) {
    HapticFeedback.selectionClick();
    final current = _selectedFriends;
    final idx = current.indexWhere((f) => f.toLowerCase() == name.toLowerCase());
    if (idx != -1) {
      current.removeAt(idx);
    } else {
      current.add(name);
    }
    setState(() {
      _friendsCtrl.text = current.join(', ');
    });
  }

  Future<void> _submit() async {
    final amount = double.tryParse(_amountCtrl.text.replaceAll(',', '').trim());
    if (amount == null || amount <= 0) {
      HapticFeedback.heavyImpact();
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

    final existing = widget.initial;
    final keptSettled = existing == null
        ? <String>[]
        : existing.settled.where((f) => friends.contains(f)).toList();

    final expense = Expense(
      id: existing?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
      merchant: _merchantCtrl.text.trim().isEmpty
          ? _category
          : _merchantCtrl.text.trim(),
      amount: amount,
      category: _category,
      date: _selectedDate,
      paymentMode: _paymentMode,
      splitWith: friends,
      settled: keptSettled,
      autoDetected: existing?.autoDetected ?? false,
      isFixed: _isFixed,
    );

    await widget.onSave(expense);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    final isEdit = widget.initial != null;
    final accent =
        _isFixed ? const Color(0xFFB388FF) : categoryColor(_category);
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        14,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: onSurface.withAlpha(70),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isEdit
                      ? 'Edit Expense'
                      : (_isFixed ? 'Log Fixed / Auto-Pay' : 'Log Manual Payment'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (isEdit)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onDuplicateToday != null)
                        IconButton(
                          tooltip: 'Log again for today',
                          icon: const Icon(Icons.copy_all_outlined),
                          onPressed: () {
                            Navigator.pop(context);
                            widget.onDuplicateToday!();
                          },
                        ),
                      if (widget.onDelete != null)
                        IconButton(
                          tooltip: 'Delete expense',
                          icon: const Icon(
                            Icons.delete_outline,
                            color: Colors.redAccent,
                          ),
                          onPressed: () {
                            Navigator.pop(context);
                            widget.onDelete!();
                          },
                        ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 10),
            AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: accent.withAlpha(28),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withAlpha(115), width: 1.2),
              ),
              child: Row(
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: CircleAvatar(
                      key: ValueKey('$_category$_isFixed'),
                      backgroundColor: accent.withAlpha(48),
                      child: Icon(
                        _isFixed ? Icons.autorenew : categoryIcon(_category),
                        color: accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isFixed
                              ? 'Fixed / SIP • Excluded from daily pace'
                              : '$_category • $_paymentMode',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                        TweenAnimationBuilder<double>(
                          tween: Tween<double>(end: _liveAmount),
                          duration: const Duration(milliseconds: 220),
                          builder: (_, val, __) => Text(
                            '₹${val.toStringAsFixed(val % 1 == 0 ? 0 : 2)}',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _ModeBadge(
                    label: _paymentMode,
                    color: paymentModeColor(_paymentMode),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _isFixed
                      ? const Color(0xFFB388FF).withAlpha(140)
                      : onSurface.withAlpha(32),
                ),
                color: _isFixed
                    ? const Color(0xFFB388FF).withAlpha(22)
                    : Colors.transparent,
              ),
              child: SwitchListTile(
                dense: true,
                secondary: Icon(
                  Icons.autorenew,
                  color: _isFixed ? const Color(0xFFB388FF) : Colors.grey,
                ),
                title: const Text(
                  'Fixed / Auto-Pay / SIP',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                subtitle: const Text(
                  'Exclude from daily safe-to-spend budget',
                  style: TextStyle(fontSize: 11),
                ),
                value: _isFixed,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _isFixed = v;
                    if (v && _paymentMode == 'Cash') _paymentMode = 'UPI';
                  });
                },
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: kPaymentModes.map((mode) {
                return BouncyTap(
                  scaleFactor: 0.92,
                  child: ChoiceChip(
                    avatar: Icon(
                      paymentModeIcon(mode),
                      size: 16,
                      color: paymentModeColor(mode),
                    ),
                    label: Text(mode == 'UPI' ? 'UPI / Online' : mode),
                    selected: _paymentMode == mode,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _paymentMode = mode);
                    },
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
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
                    key: ValueKey('exp_cat_$_category'),
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                    ),
                    items: kCategories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _category = v;
                          if (v == 'Investments & SIP') _isFixed = true;
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _merchantCtrl,
              decoration: InputDecoration(
                labelText: 'Merchant / Note',
                hintText: _isFixed
                    ? 'e.g. Jio Fiber, Mutual Fund SIP, Hostel Fee'
                    : (_paymentMode == 'Cash'
                        ? 'e.g. Auto fare, Chai, Canteen, Laundry'
                        : 'e.g. Missed Navi UPI, Mess Bill, Zomato'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                BouncyTap(
                  scaleFactor: 0.92,
                  child: ChoiceChip(
                    label: const Text('Today'),
                    selected: _isSameDay(_selectedDate, now),
                    onSelected: (_) => setState(() => _selectedDate = now),
                  ),
                ),
                BouncyTap(
                  scaleFactor: 0.92,
                  child: ChoiceChip(
                    label: const Text('Yesterday'),
                    selected: _isSameDay(_selectedDate, yesterday),
                    onSelected: (_) =>
                        setState(() => _selectedDate = yesterday),
                  ),
                ),
                BouncyTap(
                  scaleFactor: 0.92,
                  child: ActionChip(
                    avatar: const Icon(Icons.calendar_today, size: 15),
                    label: Text(
                      '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}',
                    ),
                    onPressed: _pickCustomDate,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _friendsCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Split with Friends (optional)',
                hintText: 'Comma-separated: Ravi, Kiran',
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.knownFriends.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: widget.knownFriends.take(10).map((name) {
                  final active = _selectedFriends
                      .any((f) => f.toLowerCase() == name.toLowerCase());
                  return BouncyTap(
                    scaleFactor: 0.92,
                    child: FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(name, style: const TextStyle(fontSize: 12)),
                      selected: active,
                      onSelected: (_) => _toggleKnownFriend(name),
                    ),
                  );
                }).toList(),
              ),
            ],
            const Divider(height: 24),
            AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              child: _paymentMode != 'Cash'
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TextField(
                        controller: _smsCtrl,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: 'Paste Missed UPI / Bank SMS (optional)',
                          hintText: 'Auto-fills amount, merchant & category',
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
                    )
                  : const SizedBox.shrink(),
            ),
            Row(
              children: [
                Expanded(
                  child: BouncyTap(
                    child: OutlinedButton.icon(
                      onPressed: _loadingAi
                          ? null
                          : () => _pickReceipt(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt, size: 18),
                      label: const Text('Scan Bill'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: BouncyTap(
                    child: OutlinedButton.icon(
                      onPressed: _loadingAi
                          ? null
                          : () => _pickReceipt(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library, size: 18),
                      label: const Text('Upload Bill'),
                    ),
                  ),
                ),
              ],
            ),
            if (_loadingAi) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 14),
            BouncyTap(
              child: FilledButton(
                onPressed: _submit,
                child: Text(isEdit ? 'Save Changes' : 'Save Expense'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickTemplatesManagerSheet extends StatefulWidget {
  final List<QuickTemplate> Function() getTemplates;
  final Future<void> Function(QuickTemplate) onUpsert;
  final Future<void> Function(String) onDelete;
  final Future<void> Function(int, int) onMove;
  final Future<void> Function() onReset;

  const _QuickTemplatesManagerSheet({
    required this.getTemplates,
    required this.onUpsert,
    required this.onDelete,
    required this.onMove,
    required this.onReset,
  });

  @override
  State<_QuickTemplatesManagerSheet> createState() =>
      _QuickTemplatesManagerSheetState();
}

class _QuickTemplatesManagerSheetState
    extends State<_QuickTemplatesManagerSheet> {
  Future<void> _openEditor({QuickTemplate? initial}) async {
    final result = await showDialog<QuickTemplate>(
      context: context,
      builder: (_) => _QuickTemplateEditorDialog(initial: initial),
    );
    if (result != null) {
      await widget.onUpsert(result);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final templates = widget.getTemplates();
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final muted = onSurface.withAlpha(155);
    final primary = Theme.of(context).colorScheme.primary;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: onSurface.withAlpha(70),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          Row(
            children: [
              Icon(Icons.bolt, color: primary, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '1-Tap Quick Log Templates',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () async {
                  await widget.onReset();
                  if (mounted) setState(() {});
                },
                child: const Text('Reset'),
              ),
            ],
          ),
          Text(
            'Tap any chip to edit it, reorder with arrows, or add your own daily shortcuts.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: templates.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'No quick templates yet.\nTap "Add Template" below to create one.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted),
                      ),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: templates.length,
                    itemBuilder: (_, idx) {
                      final tpl = templates[idx];
                      final modeColor = paymentModeColor(tpl.paymentMode);
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          dense: true,
                          onTap: () => _openEditor(initial: tpl),
                          leading: CircleAvatar(
                            radius: 18,
                            backgroundColor: modeColor.withAlpha(38),
                            child: Icon(
                              paymentModeIcon(tpl.paymentMode),
                              size: 18,
                              color: modeColor,
                            ),
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  tpl.label,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              if (tpl.isFixed) ...[
                                const SizedBox(width: 6),
                                const _ModeBadge(
                                  label: 'Fixed',
                                  color: Color(0xFFB388FF),
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            '${tpl.merchant} • ${tpl.category} • ${tpl.paymentMode}',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: muted),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (idx > 0)
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Move up',
                                  icon: const Icon(Icons.arrow_upward, size: 17),
                                  onPressed: () async {
                                    await widget.onMove(idx, -1);
                                    if (mounted) setState(() {});
                                  },
                                ),
                              if (idx < templates.length - 1)
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Move down',
                                  icon:
                                      const Icon(Icons.arrow_downward, size: 17),
                                  onPressed: () async {
                                    await widget.onMove(idx, 1);
                                    if (mounted) setState(() {});
                                  },
                                ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Delete template',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () async {
                                  await widget.onDelete(tpl.id);
                                  if (mounted) setState(() {});
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 10),
          BouncyTap(
            child: FilledButton.icon(
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add),
              label: const Text('Add Quick Template'),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickTemplateEditorDialog extends StatefulWidget {
  final QuickTemplate? initial;

  const _QuickTemplateEditorDialog({this.initial});

  @override
  State<_QuickTemplateEditorDialog> createState() =>
      _QuickTemplateEditorDialogState();
}

class _QuickTemplateEditorDialogState
    extends State<_QuickTemplateEditorDialog> {
  late final TextEditingController _merchantCtrl;
  late final TextEditingController _amountCtrl;
  late final TextEditingController _labelCtrl;
  late String _category;
  late String _paymentMode;
  late bool _isFixed;

  @override
  void initState() {
    super.initState();
    final t = widget.initial;
    _merchantCtrl = TextEditingController(text: t?.merchant ?? '');
    _amountCtrl = TextEditingController(
      text: t == null
          ? ''
          : (t.amount % 1 == 0
              ? t.amount.toStringAsFixed(0)
              : t.amount.toStringAsFixed(2)),
    );
    _labelCtrl = TextEditingController(text: t?.label ?? '');
    _category = t?.category ?? 'Food';
    _paymentMode = t?.paymentMode ?? 'Cash';
    _isFixed = t?.isFixed ?? false;
  }

  @override
  void dispose() {
    _merchantCtrl.dispose();
    _amountCtrl.dispose();
    _labelCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final merchant = _merchantCtrl.text.trim();
    final amount =
        double.tryParse(_amountCtrl.text.replaceAll(',', '').trim());
    if (merchant.isEmpty || amount == null || amount <= 0) {
      HapticFeedback.heavyImpact();
      return;
    }

    final amtText =
        amount % 1 == 0 ? amount.toStringAsFixed(0) : amount.toStringAsFixed(2);
    final customLabel = _labelCtrl.text.trim();
    final finalLabel =
        customLabel.isEmpty ? '$merchant ₹$amtText' : customLabel;

    final tpl = QuickTemplate(
      id: widget.initial?.id ??
          'tpl_${DateTime.now().millisecondsSinceEpoch}',
      label: finalLabel,
      merchant: merchant,
      amount: amount,
      category: _category,
      paymentMode: _paymentMode,
      isFixed: _isFixed,
    );
    Navigator.pop(context, tpl);
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initial != null;
    return AlertDialog(
      title: Text(isEdit ? 'Edit Quick Template' : 'New Quick Template'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _merchantCtrl,
              autofocus: !isEdit,
              decoration: const InputDecoration(
                labelText: 'Merchant / Expense Name',
                hintText: 'e.g. Cold Coffee, Bus Ticket',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Amount (₹)',
                hintText: '40',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _labelCtrl,
              decoration: const InputDecoration(
                labelText: 'Chip Label (optional)',
                hintText: 'Auto: Name ₹Amount',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey('tpl_cat_$_category'),
              initialValue: _category,
              decoration: const InputDecoration(
                labelText: 'Category',
                border: OutlineInputBorder(),
              ),
              items: kCategories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  setState(() {
                    _category = v;
                    if (v == 'Investments & SIP') _isFixed = true;
                  });
                }
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: kPaymentModes.map((mode) {
                return ChoiceChip(
                  avatar: Icon(
                    paymentModeIcon(mode),
                    size: 15,
                    color: paymentModeColor(mode),
                  ),
                  label: Text(mode),
                  selected: _paymentMode == mode,
                  onSelected: (_) => setState(() => _paymentMode = mode),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text(
                'Mark as Fixed / Auto-Pay',
                style: TextStyle(fontSize: 13),
              ),
              value: _isFixed,
              onChanged: (v) => setState(() => _isFixed = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(isEdit ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}

class _StatMiniCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatMiniCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(150);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 13, color: color),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExtraFundsSheet extends StatefulWidget {
  final List<ExtraFund> Function() getMonthFunds;
  final double Function() getMonthExtraTotal;
  final double baseBudget;
  final String Function(DateTime) fmtDate;
  final Future<void> Function(ExtraFund) onAdd;
  final Future<void> Function(String) onDelete;

  const _ExtraFundsSheet({
    required this.getMonthFunds,
    required this.getMonthExtraTotal,
    required this.baseBudget,
    required this.fmtDate,
    required this.onAdd,
    required this.onDelete,
  });

  @override
  State<_ExtraFundsSheet> createState() => _ExtraFundsSheetState();
}

class _ExtraFundsSheetState extends State<_ExtraFundsSheet> {
  final _sourceCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  String _mode = 'UPI';

  @override
  void dispose() {
    _sourceCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amt = double.tryParse(
      _amountCtrl.text.replaceAll(',', '').trim(),
    );
    if (amt == null || amt <= 0) {
      HapticFeedback.heavyImpact();
      return;
    }
    final fund = ExtraFund(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      source: _sourceCtrl.text.trim().isEmpty
          ? 'Extra Money'
          : _sourceCtrl.text.trim(),
      amount: amt,
      date: DateTime.now(),
      paymentMode: _mode,
    );
    await widget.onAdd(fund);
    _amountCtrl.clear();
    _sourceCtrl.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final monthFunds = widget.getMonthFunds();
    final monthExtraTotal = widget.getMonthExtraTotal();
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final muted = onSurface.withAlpha(155);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: onSurface.withAlpha(70),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const Text(
              'Extra Money / Repayments',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              "Boosts only this month's budget (+₹${monthExtraTotal.toStringAsFixed(0)}). Your base ₹${widget.baseBudget.toStringAsFixed(0)} budget resets automatically next month.",
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _amountCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Amount (₹)',
                      hintText: '500',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _sourceCtrl,
                    decoration: const InputDecoration(
                      labelText: 'From / Note',
                      hintText: 'e.g. Ravi repaid, Home',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: kPaymentModes.map((m) {
                return ChoiceChip(
                  avatar: Icon(
                    paymentModeIcon(m),
                    size: 16,
                    color: paymentModeColor(m),
                  ),
                  label: Text(m),
                  selected: _mode == m,
                  onSelected: (_) => setState(() => _mode = m),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            BouncyTap(
              child: FilledButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.add_circle_outline),
                label: const Text("Add to This Month's Budget"),
              ),
            ),
            if (monthFunds.isNotEmpty) ...[
              const Divider(height: 26),
              Text(
                'Added This Month (${monthFunds.length})',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              ...monthFunds.map((f) => Card(
                    margin: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      dense: true,
                      leading: const CircleAvatar(
                        backgroundColor: Color(0x3300E676),
                        child: Icon(
                          Icons.south_west,
                          color: Colors.greenAccent,
                          size: 18,
                        ),
                      ),
                      title: Text(
                        f.source,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${f.paymentMode} • ${widget.fmtDate(f.date)}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '+₹${f.amount.toStringAsFixed(0)}',
                            style: const TextStyle(
                              color: Colors.greenAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () async {
                              await widget.onDelete(f.id);
                              if (mounted) setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  )),
            ],
          ],
        ),
      ),
    );
  }
}

class _TextPromptDialog extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String labelText;
  final String hintText;
  final String confirmLabel;
  final int maxLines;

  const _TextPromptDialog({
    required this.title,
    required this.labelText,
    required this.hintText,
    required this.confirmLabel,
    this.subtitle,
    this.maxLines = 1,
  });

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.subtitle != null) ...[
            Text(widget.subtitle!, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _ctrl,
            autofocus: true,
            maxLines: widget.maxLines,
            decoration: InputDecoration(
              labelText: widget.labelText,
              hintText: widget.hintText,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _AddSavingsGoalDialog extends StatefulWidget {
  const _AddSavingsGoalDialog();

  @override
  State<_AddSavingsGoalDialog> createState() => _AddSavingsGoalDialogState();
}

class _AddSavingsGoalDialogState extends State<_AddSavingsGoalDialog> {
  final _titleCtrl = TextEditingController();
  final _targetCtrl = TextEditingController();

  @override
  void dispose() {
    _titleCtrl.dispose();
    _targetCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    final target = double.tryParse(_targetCtrl.text.replaceAll(',', '').trim()) ?? 0;
    if (title.isEmpty || target <= 0) {
      HapticFeedback.heavyImpact();
      return;
    }
    Navigator.pop(
      context,
      SavingsGoal(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        target: target,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New Savings Goal'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _titleCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Goal Name',
              hintText: 'e.g. Headphones, Trip, Exam Fee',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _targetCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Target Amount (₹)',
              hintText: '2500',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Create'),
        ),
      ],
    );
  }
}
