import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// ---------------------------------------------------------------------------
// Invoxa by GEM — invoice app for small businesses.
// Premium glossy black + metallic gold design (shiny, realistic).
// ---------------------------------------------------------------------------

// Appearance (Profile -> Appearance). Glossy accent treatments.
// Globals are loaded from SharedPreferences in main() before first frame,
// and themeVersion rebuilds the app instantly when they change.
bool kLightMode = false;
int kAccentIndex = 0;

class AccentOption {
  const AccentOption(this.name, this.color);
  final String name;
  final Color color;
}

const List<AccentOption> kAccents = <AccentOption>[
  AccentOption('Gold', Color(0xFFE8B33C)),
  AccentOption('Emerald', Color(0xFF1FA97A)),
  AccentOption('Royal Blue', Color(0xFF2F6BFF)),
  AccentOption('Purple', Color(0xFF7C4DFF)),
  AccentOption('Rose', Color(0xFFE5484D)),
  AccentOption('Teal', Color(0xFF0E9594)),
  AccentOption('Orange', Color(0xFFF0762B)),
];

final ValueNotifier<int> themeVersion = ValueNotifier<int>(0);

Color get kAccent => kAccents[kAccentIndex].color;
Color get kBg =>
    kLightMode ? const Color(0xFFF3EFE6) : const Color(0xFF080809);
Color get kCard => kLightMode ? Colors.white : const Color(0xFF17171B);
Color get kCardAlt =>
    kLightMode ? const Color(0xFFEDE8DC) : const Color(0xFF222228);
Color get kGold => kAccent;
const Color kGreen = Color(0xFF2ECC71);
Color get kMuted =>
    kLightMode ? const Color(0xFF666666) : const Color(0xFF9A9A9A);
Color get kBorder =>
    kLightMode ? const Color(0xFFE2DCCB) : const Color(0xFF2C2C33);
Color get kText => kLightMode ? const Color(0xFF161616) : Colors.white;
Color onColor(Color c) =>
    c.computeLuminance() > 0.35 ? Colors.black : Colors.white;
Color get kOnAccent => onColor(kAccent);

/// Lighten (positive) or darken (negative) a color, keeping its hue.
Color shade(Color c, double amount) {
  final HSLColor hsl = HSLColor.fromColor(c);
  final double l = (hsl.lightness + amount).clamp(0.0, 1.0).toDouble();
  return hsl.withLightness(l).toColor();
}

/// Metallic, glossy gradient for an accent color (bright sheen top-left).
LinearGradient glossy(Color c) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[shade(c, 0.16), c, shade(c, -0.10)],
      stops: const <double>[0.0, 0.45, 1.0],
    );

/// Subtle layered card surface with depth (dark glass / warm white).
LinearGradient cardGradient() => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: kLightMode
          ? const <Color>[Colors.white, Color(0xFFFBF7EC)]
          : const <Color>[Color(0xFF1E1E24), Color(0xFF121216)],
    );

List<BoxShadow> premiumShadow([Color? glow]) => <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: kLightMode ? 0.10 : 0.45),
        blurRadius: 18,
        offset: const Offset(0, 8),
      ),
      if (glow != null)
        BoxShadow(
          color: glow.withValues(alpha: 0.28),
          blurRadius: 22,
          offset: const Offset(0, 6),
        ),
    ];

BoxDecoration premiumCard({double radius = 20, Color? glow}) => BoxDecoration(
      gradient: cardGradient(),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
          color: kLightMode
              ? const Color(0xFFE7DFC9)
              : Colors.white.withValues(alpha: 0.07)),
      boxShadow: premiumShadow(glow),
    );

Future<void> saveAppearance() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await prefs.setBool('theme_light', kLightMode);
  await prefs.setInt('theme_accent_index', kAccentIndex);
}

/// Current app version. Bump together with pubspec.yaml and version.json.
const String currentVersion = '1.0.6';

String _grouped(double value) {
  final bool negative = value < 0;
  final double abs = value.abs();
  final bool whole = abs == abs.roundToDouble();
  final String fixed = abs.toStringAsFixed(whole ? 0 : 2);
  final List<String> parts = fixed.split('.');
  final String digits = parts[0];
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  final String decimals = parts.length > 1 ? '.${parts[1]}' : '';
  return '${negative ? '-' : ''}$out$decimals';
}

/// Naira formatting for the UI, e.g. ₦50,000
String money(double value) => '₦${_grouped(value)}';

/// PDF-safe formatting (standard PDF fonts have no ₦ glyph).
String moneyPdf(double value) => 'NGN ${_grouped(value)}';

const List<String> _months = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String fmtDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';


// ---------------------------------------------------------------------------
// In-app update alert
// Checks version.json on GitHub; if a newer version exists, offers download.
// Silent on failure/offline unless the user tapped "Check for updates".
// ---------------------------------------------------------------------------

bool _isNewerVersion(String latest, String current) {
  List<int> parse(String v) => v
      .split('.')
      .map((String part) => int.tryParse(part.trim()) ?? 0)
      .toList();
  final List<int> a = parse(latest);
  final List<int> b = parse(current);
  final int len = a.length > b.length ? a.length : b.length;
  for (int i = 0; i < len; i++) {
    final int av = i < a.length ? a[i] : 0;
    final int bv = i < b.length ? b[i] : 0;
    if (av != bv) return av > bv;
  }
  return false;
}

Future<void> checkForUpdates(BuildContext context,
    {bool manual = false}) async {
  try {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(
              'https://raw.githubusercontent.com/greatmondayekele-prog/invoxa/main/version.json'))
          .timeout(const Duration(seconds: 6));
      final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) {
        throw const HttpException('version check failed');
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      final Map<String, dynamic> data =
          jsonDecode(body) as Map<String, dynamic>;
      final String latest = (data['latest_version'] ?? '') as String;
      final String downloadUrl = (data['download_url'] ?? '') as String;
      final String notes = (data['notes'] ?? '') as String;
      if (!context.mounted) return;
      if (latest.isNotEmpty && _isNewerVersion(latest, currentVersion)) {
        await showDialog<void>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            backgroundColor: kCard,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20)),
            title: const Text('Update available',
                style: TextStyle(fontWeight: FontWeight.bold)),
            content: Text(
              notes.isEmpty
                  ? 'Invoxa $latest is ready.'
                  : 'Invoxa $latest is ready.\n\n$notes',
              style: TextStyle(color: kMuted),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child:
                    Text('Later', style: TextStyle(color: kMuted)),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.of(dialogContext).pop();
                  if (downloadUrl.isNotEmpty) {
                    try {
                      await launchUrl(Uri.parse(downloadUrl),
                          mode: LaunchMode.externalApplication);
                    } catch (_) {
                      // Ignore: browser unavailable.
                    }
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: kGold,
                  foregroundColor: kOnAccent,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Download update',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
      } else if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("You're on the latest version")),
        );
      }
    } finally {
      client.close(force: true);
    }
  } catch (_) {
    if (manual && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("Couldn't check for updates. Try again later.")),
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Models
// ---------------------------------------------------------------------------

class InvoiceItem {
  InvoiceItem({required this.name, required this.qty, required this.price});

  String name;
  double qty;
  double price;

  double get total => qty * price;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'qty': qty,
        'price': price,
      };

  factory InvoiceItem.fromJson(Map<String, dynamic> json) => InvoiceItem(
        name: (json['name'] ?? '') as String,
        qty: ((json['qty'] ?? 1) as num).toDouble(),
        price: ((json['price'] ?? 0) as num).toDouble(),
      );
}

class Invoice {
  Invoice({
    required this.id,
    required this.number,
    required this.customer,
    required this.phone,
    required this.date,
    required this.dueDate,
    required this.items,
    required this.discountPct,
    required this.vatPct,
    required this.notes,
    required this.paid,
    this.isFavorite = false,
  });

  String id;
  String number;
  String customer;
  String phone;
  DateTime date;
  DateTime? dueDate;
  List<InvoiceItem> items;
  double discountPct;
  double vatPct;
  String notes;
  bool paid;
  bool isFavorite;

  double get subtotal =>
      items.fold<double>(0, (double sum, InvoiceItem i) => sum + i.total);
  double get discountAmount => subtotal * discountPct / 100;
  double get vatAmount => (subtotal - discountAmount) * vatPct / 100;
  double get total => subtotal - discountAmount + vatAmount;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'number': number,
        'customer': customer,
        'phone': phone,
        'date': date.toIso8601String(),
        'dueDate': dueDate?.toIso8601String(),
        'items': items.map((InvoiceItem i) => i.toJson()).toList(),
        'discountPct': discountPct,
        'vatPct': vatPct,
        'notes': notes,
        'paid': paid,
        'isFavorite': isFavorite,
      };

  factory Invoice.fromJson(Map<String, dynamic> json) => Invoice(
        id: (json['id'] ?? '') as String,
        number: (json['number'] ?? '') as String,
        customer: (json['customer'] ?? '') as String,
        phone: (json['phone'] ?? '') as String,
        date: DateTime.tryParse((json['date'] ?? '') as String) ??
            DateTime.now(),
        dueDate: json['dueDate'] == null
            ? null
            : DateTime.tryParse(json['dueDate'] as String),
        items: ((json['items'] ?? <dynamic>[]) as List<dynamic>)
            .map((dynamic e) =>
                InvoiceItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        discountPct: ((json['discountPct'] ?? 0) as num).toDouble(),
        vatPct: ((json['vatPct'] ?? 0) as num).toDouble(),
        notes: (json['notes'] ?? '') as String,
        paid: (json['paid'] ?? false) as bool,
        isFavorite: (json['isFavorite'] ?? false) as bool,
      );
}

class BusinessProfile {
  BusinessProfile({
    this.name = '',
    this.phone = '',
    this.email = '',
    this.address = '',
    this.bankName = '',
    this.accountNumber = '',
    this.accountName = '',
    this.logoBase64 = '',
  });

  String name;
  String phone;
  String email;
  String address;
  String bankName;
  String accountNumber;
  String accountName;
  String logoBase64;

  Uint8List? get logoBytes {
    if (logoBase64.isEmpty) return null;
    try {
      return base64Decode(logoBase64);
    } catch (_) {
      return null;
    }
  }

  String get displayName =>
      name.trim().isEmpty ? 'Your Business' : name.trim();

  bool get hasBank =>
      bankName.trim().isNotEmpty || accountNumber.trim().isNotEmpty;

  String get bankText {
    final List<String> lines = <String>[];
    if (bankName.trim().isNotEmpty) lines.add('Bank: ${bankName.trim()}');
    if (accountNumber.trim().isNotEmpty) {
      lines.add('Account Number: ${accountNumber.trim()}');
    }
    if (accountName.trim().isNotEmpty) {
      lines.add('Account Name: ${accountName.trim()}');
    }
    return lines.join('\n');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'phone': phone,
        'email': email,
        'address': address,
        'bankName': bankName,
        'accountNumber': accountNumber,
        'accountName': accountName,
        'logoBase64': logoBase64,
      };

  factory BusinessProfile.fromJson(Map<String, dynamic> json) =>
      BusinessProfile(
        name: (json['name'] ?? '') as String,
        phone: (json['phone'] ?? '') as String,
        email: (json['email'] ?? '') as String,
        address: (json['address'] ?? '') as String,
        bankName: (json['bankName'] ?? '') as String,
        accountNumber: (json['accountNumber'] ?? '') as String,
        accountName: (json['accountName'] ?? '') as String,
        logoBase64: (json['logoBase64'] ?? '') as String,
      );
}

// ---------------------------------------------------------------------------
// Local storage
// ---------------------------------------------------------------------------

class Store {
  Store(this._prefs);

  final SharedPreferences _prefs;

  BusinessProfile profile = BusinessProfile();
  List<Invoice> invoices = <Invoice>[];
  int counter = 1;

  static Future<Store> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final Store store = Store(prefs);

    final String? profileJson = prefs.getString('profile');
    if (profileJson != null) {
      store.profile = BusinessProfile.fromJson(
          jsonDecode(profileJson) as Map<String, dynamic>);
    }

    final String? invoicesJson = prefs.getString('invoices');
    if (invoicesJson != null) {
      store.invoices = (jsonDecode(invoicesJson) as List<dynamic>)
          .map((dynamic e) => Invoice.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    store.counter = prefs.getInt('counter') ?? 1;

    if (!(prefs.getBool('seeded') ?? false)) {
      // One clearly-labelled sample so the first open is not empty.
      store.invoices = <Invoice>[
        Invoice(
          id: 'sample-1',
          number: 'INV-0001',
          customer: 'Sample Customer',
          phone: '',
          date: DateTime.now(),
          dueDate: DateTime.now().add(const Duration(days: 7)),
          items: <InvoiceItem>[
            InvoiceItem(name: 'Logo design', qty: 1, price: 50000),
          ],
          discountPct: 0,
          vatPct: 0,
          notes: 'Sample invoice — delete me anytime.',
          paid: false,
        ),
      ];
      store.counter = 2;
      await prefs.setBool('seeded', true);
      await store.saveInvoices();
      await store.saveCounter();
    }

    store._sort();
    return store;
  }

  void _sort() {
    invoices.sort((Invoice a, Invoice b) => b.date.compareTo(a.date));
  }

  String nextNumber() => 'INV-${counter.toString().padLeft(4, '0')}';

  Future<void> saveProfile() async {
    await _prefs.setString('profile', jsonEncode(profile.toJson()));
  }

  Future<void> saveInvoices() async {
    _sort();
    await _prefs.setString(
      'invoices',
      jsonEncode(invoices.map((Invoice i) => i.toJson()).toList()),
    );
  }

  Future<void> saveCounter() async {
    await _prefs.setInt('counter', counter);
  }
}

// ---------------------------------------------------------------------------
// App root
// ---------------------------------------------------------------------------

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    kLightMode = prefs.getBool('theme_light') ?? false;
    final int idx = prefs.getInt('theme_accent_index') ?? 0;
    if (idx >= 0 && idx < kAccents.length) kAccentIndex = idx;
  } catch (_) {
    // Defaults: dark + gold.
  }
  runApp(const InvoxaApp());
}

class InvoxaApp extends StatelessWidget {
  const InvoxaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: themeVersion,
      builder: (BuildContext context, int version, Widget? child) {
        final ColorScheme scheme = kLightMode
            ? ColorScheme.light(
                primary: kGold,
                onPrimary: kOnAccent,
                surface: kCard,
                onSurface: kText,
              )
            : ColorScheme.dark(
                primary: kGold,
                onPrimary: kOnAccent,
                surface: kCard,
                onSurface: kText,
              );
        return MaterialApp(
          title: 'Invoxa',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: kLightMode ? Brightness.light : Brightness.dark,
            scaffoldBackgroundColor: kBg,
            colorScheme: scheme,
            useMaterial3: true,
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                elevation: 6,
                shadowColor: kGold.withValues(alpha: 0.45),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                textStyle: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            floatingActionButtonTheme: FloatingActionButtonThemeData(
              elevation: 10,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30)),
            ),
            navigationBarTheme: NavigationBarThemeData(
              elevation: 12,
              shadowColor: Colors.black.withValues(alpha: 0.5),
              labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
                (Set<WidgetState> states) => TextStyle(
                  fontSize: 12,
                  fontWeight: states.contains(WidgetState.selected)
                      ? FontWeight.bold
                      : FontWeight.normal,
                  color: states.contains(WidgetState.selected)
                      ? kGold
                      : kMuted,
                ),
              ),
            ),
            snackBarTheme: SnackBarThemeData(
              backgroundColor: kCardAlt,
              contentTextStyle: TextStyle(color: kText),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
          home: const RootScreen(),
        );
      },
    );
  }
}

class RootScreen extends StatefulWidget {
  const RootScreen({super.key});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  Store? _store;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    Store.load().then((Store store) {
      if (mounted) setState(() => _store = store);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkForUpdates(context);
    });
  }

  Future<void> _saveInvoice(Invoice invoice) async {
    final Store store = _store!;
    final int index =
        store.invoices.indexWhere((Invoice i) => i.id == invoice.id);
    if (index >= 0) {
      store.invoices[index] = invoice;
    } else {
      if (invoice.number.isEmpty) {
        invoice.number = store.nextNumber();
        store.counter += 1;
        await store.saveCounter();
      }
      store.invoices.add(invoice);
    }
    await store.saveInvoices();
    if (mounted) setState(() {});
  }

  Future<void> _deleteInvoice(Invoice invoice) async {
    final Store store = _store!;
    store.invoices.removeWhere((Invoice i) => i.id == invoice.id);
    await store.saveInvoices();
    if (mounted) setState(() {});
  }

  Future<void> _togglePaid(Invoice invoice) async {
    invoice.paid = !invoice.paid;
    await _store!.saveInvoices();
    if (mounted) setState(() {});
  }

  Future<void> _toggleFavorite(Invoice invoice) async {
    invoice.isFavorite = !invoice.isFavorite;
    await _store!.saveInvoices();
    if (mounted) setState(() {});
  }

  Future<void> _saveProfile(BusinessProfile profile) async {
    _store!.profile = profile;
    await _store!.saveProfile();
    if (mounted) setState(() {});
  }

  void _openEditor([Invoice? invoice]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => InvoiceEditorScreen(
          invoice: invoice,
          onSave: _saveInvoice,
        ),
      ),
    );
  }

  void _openDetail(Invoice invoice) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => InvoiceDetailScreen(
          invoice: invoice,
          profile: _store!.profile,
          onSave: _saveInvoice,
          onDelete: _deleteInvoice,
          onTogglePaid: _togglePaid,
          onToggleFavorite: _toggleFavorite,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Store? store = _store;
    if (store == null) {
      return Scaffold(
        backgroundColor: kBg,
        body: Center(child: CircularProgressIndicator(color: kGold)),
      );
    }

    final List<Widget> tabs = <Widget>[
      HomeTab(
        store: store,
        onNew: () => _openEditor(),
        onOpen: _openDetail,
        onSeeAll: () => setState(() => _tab = 1),
        onProfile: () => setState(() => _tab = 3),
        onToggleFavorite: _toggleFavorite,
      ),
      InvoicesTab(
          store: store, onOpen: _openDetail, onToggleFavorite: _toggleFavorite),
      ReportsTab(store: store),
      ProfileTab(profile: store.profile, onSave: _saveProfile),
    ];

    return Scaffold(
      backgroundColor: kBg,
      body: IndexedStack(index: _tab, children: tabs),
      floatingActionButton: (_tab == 0 || _tab == 1)
          ? FloatingActionButton.extended(
              backgroundColor: kGold,
              foregroundColor: kOnAccent,
              elevation: 10,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30)),
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add),
              label: const Text('New Invoice',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        backgroundColor: kCard,
        indicatorColor: kGold.withValues(alpha: 0.18),
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home, color: kGold),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long, color: kGold),
            label: 'Invoices',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart, color: kGold),
            label: 'Reports',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person, color: kGold),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared widgets
// ---------------------------------------------------------------------------

Widget statusChip(bool paid) {
  final Color color = paid ? kGreen : kGold;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          color.withValues(alpha: 0.28),
          color.withValues(alpha: 0.12),
        ],
      ),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.75)),
      boxShadow: <BoxShadow>[
        BoxShadow(
            color: color.withValues(alpha: 0.22),
            blurRadius: 8,
            offset: const Offset(0, 2)),
      ],
    ),
    child: Text(
      paid ? 'PAID' : 'UNPAID',
      style: TextStyle(
        color: color,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.5,
      ),
    ),
  );
}

Widget invoiceTile(Invoice invoice, VoidCallback onTap,
    {required VoidCallback onFavorite}) {
  final String initial = invoice.customer.trim().isEmpty
      ? '?'
      : invoice.customer.trim()[0].toUpperCase();
  return Container(
    margin: const EdgeInsets.only(bottom: 12),
    decoration: premiumCard(radius: 18),
    child: ListTile(
      onTap: onTap,
      contentPadding:
          const EdgeInsets.only(left: 16, right: 4, top: 8, bottom: 8),
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          gradient: glossy(kGold),
          borderRadius: BorderRadius.circular(14),
          boxShadow: premiumShadow(kGold),
        ),
        alignment: Alignment.center,
        child: Text(
          initial,
          style: TextStyle(
            color: kOnAccent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
      ),
      title: Text(
        invoice.customer,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${invoice.number}  •  ${fmtDate(invoice.date)}',
        style: TextStyle(color: kMuted),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                money(invoice.total),
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 4),
              statusChip(invoice.paid),
            ],
          ),
          IconButton(
            onPressed: onFavorite,
            tooltip: invoice.isFavorite
                ? 'Remove from favorites'
                : 'Add to favorites',
            icon: Icon(
              invoice.isFavorite ? Icons.star : Icons.star_border,
              color: invoice.isFavorite ? kGold : kMuted,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget statCard(String label, String value, Color accent,
    {IconData icon = Icons.check_circle_outline,
    String? subtitle,
    bool filled = false}) {
  final Color fg = filled ? onColor(accent) : kText;
  final Color sub = filled ? onColor(accent).withValues(alpha: 0.75) : kMuted;
  return Container(
    padding: const EdgeInsets.all(18),
    decoration: filled
        ? BoxDecoration(
            gradient: glossy(accent),
            borderRadius: BorderRadius.circular(22),
            boxShadow: premiumShadow(accent),
          )
        : premiumCard(radius: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, color: filled ? fg : accent, size: 26),
        const SizedBox(height: 12),
        Text(label,
            style: TextStyle(
                color: filled ? fg : kMuted,
                fontSize: 14,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
                color: fg, fontSize: 26, fontWeight: FontWeight.bold, letterSpacing: 0.2),
          ),
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(subtitle, style: TextStyle(color: sub, fontSize: 12)),
        ],
      ],
    ),
  );
}

InputDecoration fieldDecoration(String label, {String? hint}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    labelStyle: TextStyle(color: kMuted),
    hintStyle: TextStyle(color: kMuted),
    filled: true,
    fillColor: kCard,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: kBorder),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: kBorder),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: kGold, width: 2),
    ),
  );
}

Widget sectionTitle(String text) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      text,
      style: const TextStyle(
          fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 0.2),
    ),
  );
}

// ---------------------------------------------------------------------------
// Home tab
// ---------------------------------------------------------------------------

class HomeTab extends StatelessWidget {
  const HomeTab({
    super.key,
    required this.store,
    required this.onNew,
    required this.onOpen,
    required this.onSeeAll,
    required this.onProfile,
    required this.onToggleFavorite,
  });

  final Store store;
  final VoidCallback onNew;
  final void Function(Invoice) onOpen;
  final VoidCallback onSeeAll;
  final VoidCallback onProfile;
  final Future<void> Function(Invoice) onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final double totalInvoiced = store.invoices
        .fold<double>(0, (double s, Invoice i) => s + i.total);
    final double paidTotal = store.invoices
        .where((Invoice i) => i.paid)
        .fold<double>(0, (double s, Invoice i) => s + i.total);
    final double outstanding = totalInvoiced - paidTotal;
    final List<Invoice> recent = store.invoices.take(5).toList();

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
        children: <Widget>[
          Row(
            children: <Widget>[
              if (store.profile.logoBytes != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    store.profile.logoBytes!,
                    width: 48,
                    height: 48,
                    fit: BoxFit.contain,
                  ),
                )
              else
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/icon.png',
                  width: 48,
                  height: 48,
                  errorBuilder: (BuildContext context, Object error,
                          StackTrace? stack) =>
                      Container(
                    width: 48,
                    height: 48,
                    color: kGold,
                    child: Icon(Icons.receipt_long, color: kOnAccent),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('Invoxa',
                      style: TextStyle(
                          fontSize: 24, fontWeight: FontWeight.bold)),
                  Text(
                      store.profile.name.trim().isEmpty
                          ? 'Invoices. Receipts. Paid.'
                          : store.profile.name.trim(),
                      style: TextStyle(color: kMuted, fontSize: 13)),
                ],
              ),
              const Spacer(),
              Container(
                decoration: premiumCard(radius: 30),
                child: IconButton(
                  onPressed: onProfile,
                  icon: Icon(Icons.settings_outlined, color: kGold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (store.profile.name.trim().isEmpty) ...<Widget>[
            GestureDetector(
              onTap: onProfile,
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: cardGradient(),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                      color: kGold.withValues(alpha: 0.65), width: 1.5),
                  boxShadow: premiumShadow(kGold),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.storefront_outlined, color: kGold, size: 30),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text('Set up your business',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 4),
                          Text(
                            'Add your business name, logo and bank details so your invoices look like yours.',
                            style: TextStyle(color: kMuted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: kGold),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: kLightMode
                    ? <Color>[shade(kGold, 0.22), kGold, shade(kGold, -0.08)]
                    : <Color>[
                        const Color(0xFF26221A),
                        const Color(0xFF141416),
                        const Color(0xFF0C0C0E),
                      ],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                  color: kGold.withValues(alpha: kLightMode ? 0.0 : 0.35)),
              boxShadow: premiumShadow(kGold),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text('TOTAL INVOICED',
                        style: TextStyle(
                            color: kLightMode ? kOnAccent : kMuted,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.4)),
                    const Spacer(),
                    Icon(Icons.trending_up,
                        color: kLightMode ? kOnAccent : kGold, size: 20),
                  ],
                ),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    money(totalInvoiced),
                    style: TextStyle(
                        color: kLightMode ? kOnAccent : kText,
                        fontSize: 38,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.2),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                    '${store.invoices.length} invoice${store.invoices.length == 1 ? '' : 's'} total',
                    style: TextStyle(
                        color: kLightMode
                            ? kOnAccent.withValues(alpha: 0.75)
                            : kMuted,
                        fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                  child: statCard('Paid', money(paidTotal), kGold,
                      icon: Icons.check_circle_outline,
                      filled: true,
                      subtitle:
                          '${store.invoices.where((Invoice i) => i.paid).length} invoices')),
              const SizedBox(width: 12),
              Expanded(
                  child: statCard('Outstanding', money(outstanding), kGold,
                      icon: Icons.schedule_outlined,
                      subtitle:
                          '${store.invoices.where((Invoice i) => !i.paid).length} invoices')),
            ],
          ),
          const SizedBox(height: 28),
          Row(
            children: <Widget>[
              const Text('Recent invoices',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const Spacer(),
              TextButton(
                onPressed: onSeeAll,
                child: Text('See all',
                    style: TextStyle(color: kGold)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (recent.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text(
                'No invoices yet.\nTap New Invoice to create your first one.',
                textAlign: TextAlign.center,
                style: TextStyle(color: kMuted, fontSize: 15),
              ),
            )
          else
            ...recent.map((Invoice i) => invoiceTile(i, () => onOpen(i),
                onFavorite: () => onToggleFavorite(i))),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Invoices tab
// ---------------------------------------------------------------------------

class InvoicesTab extends StatefulWidget {
  const InvoicesTab({
    super.key,
    required this.store,
    required this.onOpen,
    required this.onToggleFavorite,
  });

  final Store store;
  final void Function(Invoice) onOpen;
  final Future<void> Function(Invoice) onToggleFavorite;

  @override
  State<InvoicesTab> createState() => _InvoicesTabState();
}

class _InvoicesTabState extends State<InvoicesTab> {
  String _query = '';
  String _filter = 'All';

  @override
  Widget build(BuildContext context) {
    final List<Invoice> filtered = widget.store.invoices.where((Invoice i) {
      final bool matchesFilter = _filter == 'All' ||
          (_filter == 'Paid' && i.paid) ||
          (_filter == 'Unpaid' && !i.paid) ||
          (_filter == 'Favorites' && i.isFavorite);
      final String q = _query.trim().toLowerCase();
      final bool matchesQuery = q.isEmpty ||
          i.customer.toLowerCase().contains(q) ||
          i.number.toLowerCase().contains(q);
      return matchesFilter && matchesQuery;
    }).toList();

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
        children: <Widget>[
          const Text('Invoices',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          TextField(
            onChanged: (String v) => setState(() => _query = v),
            decoration: fieldDecoration('Search customer or number')
                .copyWith(prefixIcon: Icon(Icons.search, color: kMuted)),
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children:
                  <String>['All', 'Paid', 'Unpaid', 'Favorites'].map((String f) {
              final bool selected = _filter == f;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f),
                  selected: selected,
                  onSelected: (_) => setState(() => _filter = f),
                  selectedColor: kGold,
                  checkmarkColor: kOnAccent,
                  backgroundColor: kCard,
                  labelStyle: TextStyle(
                    color: selected ? kOnAccent : kText,
                    fontWeight: FontWeight.bold,
                  ),
                  side: BorderSide(color: kBorder),
                ),
              );
              }).toList(),
            ),
          ),
          const SizedBox(height: 18),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Text(
                _filter == 'Favorites'
                    ? 'No favorite invoices yet.\nTap the star on an invoice to add it here.'
                    : 'Nothing here yet.',
                textAlign: TextAlign.center,
                style: TextStyle(color: kMuted, fontSize: 15),
              ),
            )
          else
            ...filtered.map((Invoice i) => invoiceTile(
                  i,
                  () => widget.onOpen(i),
                  onFavorite: () async {
                    await widget.onToggleFavorite(i);
                    if (mounted) setState(() {});
                  },
                )),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Reports tab
// ---------------------------------------------------------------------------

class ReportsTab extends StatelessWidget {
  const ReportsTab({super.key, required this.store});

  final Store store;

  @override
  Widget build(BuildContext context) {
    final List<Invoice> paid =
        store.invoices.where((Invoice i) => i.paid).toList();
    final List<Invoice> unpaid =
        store.invoices.where((Invoice i) => !i.paid).toList();
    final double paidTotal =
        paid.fold<double>(0, (double s, Invoice i) => s + i.total);
    final double unpaidTotal =
        unpaid.fold<double>(0, (double s, Invoice i) => s + i.total);
    final double grand = paidTotal + unpaidTotal;

    final Map<String, double> byCustomer = <String, double>{};
    for (final Invoice i in store.invoices) {
      byCustomer[i.customer] = (byCustomer[i.customer] ?? 0) + i.total;
    }
    final List<MapEntry<String, double>> top = byCustomer.entries.toList()
      ..sort((MapEntry<String, double> a, MapEntry<String, double> b) =>
          b.value.compareTo(a.value));

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        children: <Widget>[
          const Text('Reports',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          Row(
            children: <Widget>[
              Expanded(
                  child: statCard('Paid', money(paidTotal), kGold,
                      icon: Icons.check_circle_outline, filled: true)),
              const SizedBox(width: 12),
              Expanded(
                  child: statCard('Outstanding', money(unpaidTotal), kGold,
                      icon: Icons.schedule_outlined)),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: premiumCard(radius: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                sectionTitle('Summary'),
                _reportRow('Total invoices', '${store.invoices.length}'),
                _reportRow('Paid invoices', '${paid.length}'),
                _reportRow('Unpaid invoices', '${unpaid.length}'),
                _reportRow('Total invoiced', money(grand)),
                const SizedBox(height: 16),
                Text('Collected',
                    style: TextStyle(color: kMuted, fontSize: 13)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: grand == 0 ? 0 : paidTotal / grand,
                    minHeight: 12,
                    backgroundColor: kCardAlt,
                    valueColor: const AlwaysStoppedAnimation<Color>(kGreen),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  grand == 0
                      ? 'No invoices yet'
                      : '${(paidTotal / grand * 100).toStringAsFixed(0)}% of invoiced money collected',
                  style: TextStyle(color: kMuted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          sectionTitle('Top customers'),
          if (top.isEmpty)
            Text('No customers yet.',
                style: TextStyle(color: kMuted))
          else
            ...top.take(5).map((MapEntry<String, double> e) => Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: premiumCard(radius: 18),
                  child: Row(
                    children: <Widget>[
                      CircleAvatar(
                        backgroundColor: kGold,
                        child: Text(
                          e.key.trim().isEmpty
                              ? '?'
                              : e.key.trim()[0].toUpperCase(),
                          style: TextStyle(
                              color: kOnAccent,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(e.key,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                      Text(money(e.value),
                          style:
                              const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                )),
        ],
      ),
    );
  }

  Widget _reportRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: <Widget>[
          Text(label, style: TextStyle(color: kMuted)),
          const Spacer(),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Profile tab (business settings)
// ---------------------------------------------------------------------------

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key, required this.profile, required this.onSave});

  final BusinessProfile profile;
  final Future<void> Function(BusinessProfile) onSave;

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _address;
  late final TextEditingController _bankName;
  late final TextEditingController _accountNumber;
  late final TextEditingController _accountName;
  String _logoBase64 = '';

  @override
  void initState() {
    super.initState();
    final BusinessProfile p = widget.profile;
    _name = TextEditingController(text: p.name);
    _phone = TextEditingController(text: p.phone);
    _email = TextEditingController(text: p.email);
    _address = TextEditingController(text: p.address);
    _bankName = TextEditingController(text: p.bankName);
    _accountNumber = TextEditingController(text: p.accountNumber);
    _accountName = TextEditingController(text: p.accountName);
    _logoBase64 = p.logoBase64;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _address.dispose();
    _bankName.dispose();
    _accountNumber.dispose();
    _accountName.dispose();
    super.dispose();
  }

  Future<void> _save({String message = 'Business profile saved'}) async {
    await widget.onSave(BusinessProfile(
      name: _name.text.trim().isEmpty
          ? 'My Business'
          : _name.text.trim(),
      phone: _phone.text.trim(),
      email: _email.text.trim(),
      address: _address.text.trim(),
      bankName: _bankName.text.trim(),
      accountNumber: _accountNumber.text.trim(),
      accountName: _accountName.text.trim(),
      logoBase64: _logoBase64,
    ));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }


  Future<void> _pickLogo() async {
    try {
      const XTypeGroup images = XTypeGroup(
        label: 'images',
        extensions: <String>['png', 'jpg', 'jpeg', 'webp'],
        mimeTypes: <String>['image/png', 'image/jpeg', 'image/webp'],
      );
      final XFile? picked = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[images],
      );
      if (picked == null) return;
      final Uint8List raw = await picked.readAsBytes();
      if (raw.isEmpty) throw Exception('empty image');
      // Downscale to max 512px so storage stays small.
      final ui.Codec codec = await ui.instantiateImageCodec(
        raw,
        targetWidth: 512,
      );
      final ui.FrameInfo frame = await codec.getNextFrame();
      final ByteData? png =
          await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw Exception('could not decode image');
      setState(() => _logoBase64 = base64Encode(png.buffer.asUint8List()));
      await _save(message: 'Logo saved — it now shows on your invoices');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text("Couldn't add that logo. Try another image.")),
        );
      }
    }
  }

  Future<void> _removeLogo() async {
    setState(() => _logoBase64 = '');
    await _save(message: 'Logo removed');
  }

  void _setMode(bool light) {
    setState(() => kLightMode = light);
    themeVersion.value++;
    saveAppearance();
  }

  void _setAccent(int index) {
    setState(() => kAccentIndex = index);
    themeVersion.value++;
    saveAppearance();
  }

  Widget _appearanceSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: premiumCard(radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('Mode',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(child: _modeButton(false, Icons.dark_mode_outlined, 'Dark')),
              const SizedBox(width: 10),
              Expanded(child: _modeButton(true, Icons.light_mode_outlined, 'Light')),
            ],
          ),
          const SizedBox(height: 18),
          const Text('Accent color',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 14,
            children: List<Widget>.generate(kAccents.length, (int i) {
              final AccentOption option = kAccents[i];
              final bool selected = i == kAccentIndex;
              return GestureDetector(
                onTap: () => _setAccent(i),
                child: SizedBox(
                  width: 58,
                  child: Column(
                    children: <Widget>[
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          gradient: glossy(option.color),
                          shape: BoxShape.circle,
                          boxShadow: premiumShadow(option.color),
                          border: Border.all(
                            color: selected ? kText : kBorder,
                            width: selected ? 3 : 1,
                          ),
                        ),
                        child: selected
                            ? Icon(Icons.check,
                                color: onColor(option.color), size: 22)
                            : null,
                      ),
                      const SizedBox(height: 5),
                      Text(option.name,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 11,
                              color: selected ? kText : kMuted,
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal)),
                    ],
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _modeButton(bool light, IconData icon, String label) {
    final bool selected = kLightMode == light;
    return SizedBox(
      height: 50,
      child: ElevatedButton.icon(
        onPressed: () => _setMode(light),
        icon: Icon(icon, size: 20),
        label: Text(label,
            style: const TextStyle(fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: selected ? kGold : kCardAlt,
          foregroundColor: selected ? kOnAccent : kText,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
    );
  }

  Widget _logoSection() {
    Uint8List? bytes;
    if (_logoBase64.isNotEmpty) {
      try {
        bytes = base64Decode(_logoBase64);
      } catch (_) {
        bytes = null;
      }
    }
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: premiumCard(radius: 20),
      child: Row(
        children: <Widget>[
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: kBorder),
            ),
            child: bytes == null
                ? Icon(Icons.image_outlined, color: kMuted, size: 32)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Business logo',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 4),
                Text(
                  bytes == null
                      ? 'Add your logo — it shows on every invoice and PDF.'
                      : 'This logo shows on every invoice and PDF.',
                  style: TextStyle(color: kMuted, fontSize: 13),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    ElevatedButton.icon(
                      onPressed: _pickLogo,
                      icon: const Icon(Icons.upload_outlined, size: 18),
                      label: Text(bytes == null ? 'Add logo' : 'Change logo'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kGold,
                        foregroundColor: kOnAccent,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    if (bytes != null)
                      OutlinedButton(
                        onPressed: _removeLogo,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: kText,
                          side: BorderSide(color: kBorder),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Text('Remove'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController controller, String label,
      {TextInputType? keyboard, String? hint}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: controller,
        keyboardType: keyboard,
        decoration: fieldDecoration(label, hint: hint),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        children: <Widget>[
          const Text('Profile',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(
            'These details appear on every invoice you send.',
            style: TextStyle(color: kMuted),
          ),
          const SizedBox(height: 24),
          sectionTitle('Appearance'),
          _appearanceSection(),
          const SizedBox(height: 24),
          sectionTitle('Business details'),
          _logoSection(),
          const SizedBox(height: 16),
          _field(_name, 'Business name', hint: 'e.g. Your Business Name'),
          _field(_phone, 'Phone', keyboard: TextInputType.phone, hint: 'e.g. 0803 000 0000'),
          _field(_email, 'Email', keyboard: TextInputType.emailAddress, hint: 'e.g. hello@yourbusiness.com'),
          _field(_address, 'Address', hint: 'e.g. 12 Allen Avenue, Ikeja, Lagos'),
          const SizedBox(height: 10),
          sectionTitle('Bank details for payment'),
          _field(_bankName, 'Bank name', hint: 'e.g. GTBank'),
          _field(_accountNumber, 'Account number',
              keyboard: TextInputType.number, hint: 'e.g. 0123456789'),
          _field(_accountName, 'Account name', hint: 'e.g. Your Business Name'),
          const SizedBox(height: 8),
          SizedBox(
            height: 54,
            child: ElevatedButton(
              onPressed: _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: kGold,
                foregroundColor: kOnAccent,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: const Text('Save Profile',
                  style:
                      TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: premiumCard(radius: 20),
            child: Column(
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset(
                    'assets/icon.png',
                    width: 64,
                    height: 64,
                    errorBuilder: (BuildContext context, Object error,
                            StackTrace? stack) =>
                        Container(
                      width: 64,
                      height: 64,
                      color: kGold,
                      child: Icon(Icons.receipt_long, color: kOnAccent, size: 32),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Invoxa by GEM',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('Version $currentVersion',
                    style: TextStyle(color: kMuted)),
                const SizedBox(height: 4),
                Text('GEM Graphics & Animation, Lagos',
                    style: TextStyle(color: kMuted)),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () => checkForUpdates(context, manual: true),
                  icon: Icon(Icons.system_update, color: kGold),
                  label: Text('Check for updates',
                      style: TextStyle(color: kGold)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: kGold),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Invoice editor (create / edit)
// ---------------------------------------------------------------------------

class _ItemRow {
  _ItemRow({String name = '', String qty = '1', String price = ''})
      : name = TextEditingController(text: name),
        qty = TextEditingController(text: qty),
        price = TextEditingController(text: price);

  final TextEditingController name;
  final TextEditingController qty;
  final TextEditingController price;

  double get qtyValue => double.tryParse(qty.text.trim()) ?? 0;
  double get priceValue => double.tryParse(price.text.trim()) ?? 0;
  double get total => qtyValue * priceValue;

  void dispose() {
    name.dispose();
    qty.dispose();
    price.dispose();
  }
}

class InvoiceEditorScreen extends StatefulWidget {
  const InvoiceEditorScreen({super.key, this.invoice, required this.onSave});

  final Invoice? invoice;
  final Future<void> Function(Invoice) onSave;

  @override
  State<InvoiceEditorScreen> createState() => _InvoiceEditorScreenState();
}

class _InvoiceEditorScreenState extends State<InvoiceEditorScreen> {
  late final TextEditingController _customer;
  late final TextEditingController _phone;
  late final TextEditingController _notes;
  late final TextEditingController _discount;
  late final TextEditingController _vat;
  late final List<_ItemRow> _rows;
  late DateTime _date;
  DateTime? _dueDate;
  late bool _paid;
  String? _error;

  @override
  void initState() {
    super.initState();
    final Invoice? inv = widget.invoice;
    _customer = TextEditingController(text: inv?.customer ?? '');
    _phone = TextEditingController(text: inv?.phone ?? '');
    _notes = TextEditingController(text: inv?.notes ?? '');
    _discount = TextEditingController(
        text: inv == null || inv.discountPct == 0
            ? ''
            : _trimNum(inv.discountPct));
    _vat = TextEditingController(
        text: inv == null || inv.vatPct == 0 ? '' : _trimNum(inv.vatPct));
    _rows = inv == null
        ? <_ItemRow>[_ItemRow()]
        : inv.items
            .map((InvoiceItem i) => _ItemRow(
                  name: i.name,
                  qty: _trimNum(i.qty),
                  price: _trimNum(i.price),
                ))
            .toList();
    if (_rows.isEmpty) _rows.add(_ItemRow());
    _date = inv?.date ?? DateTime.now();
    _dueDate = inv?.dueDate;
    _paid = inv?.paid ?? false;
  }

  String _trimNum(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _notes.dispose();
    _discount.dispose();
    _vat.dispose();
    for (final _ItemRow row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  double get _subtotal =>
      _rows.fold<double>(0, (double s, _ItemRow r) => s + r.total);
  double get _discountPct => double.tryParse(_discount.text.trim()) ?? 0;
  double get _vatPct => double.tryParse(_vat.text.trim()) ?? 0;
  double get _discountAmount => _subtotal * _discountPct / 100;
  double get _vatAmount => (_subtotal - _discountAmount) * _vatPct / 100;
  double get _total => _subtotal - _discountAmount + _vatAmount;

  Future<void> _pickDate(bool isDue) async {
    final DateTime initial = isDue ? (_dueDate ?? _date) : _date;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      builder: (BuildContext context, Widget? child) {
        return Theme(
          data: ThemeData(
            brightness: kLightMode ? Brightness.light : Brightness.dark,
            colorScheme: kLightMode
                ? ColorScheme.light(
                    primary: kGold,
                    onPrimary: kOnAccent,
                    surface: kCard,
                    onSurface: kText,
                  )
                : ColorScheme.dark(
                    primary: kGold,
                    onPrimary: kOnAccent,
                    surface: kCard,
                    onSurface: kText,
                  ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if (picked != null) {
      setState(() {
        if (isDue) {
          _dueDate = picked;
        } else {
          _date = picked;
        }
      });
    }
  }

  Future<void> _save() async {
    final String customer = _customer.text.trim();
    final List<InvoiceItem> items = _rows
        .where((_ItemRow r) => r.name.text.trim().isNotEmpty)
        .map((_ItemRow r) => InvoiceItem(
              name: r.name.text.trim(),
              qty: r.qtyValue <= 0 ? 1 : r.qtyValue,
              price: r.priceValue,
            ))
        .toList();

    String? error;
    if (customer.isEmpty) {
      error = 'Enter the customer name.';
    } else if (items.isEmpty) {
      error = 'Add at least one item.';
    } else if (items.any((InvoiceItem i) => i.price <= 0)) {
      error = 'Every item needs a price above zero.';
    }

    if (error != null) {
      setState(() => _error = error);
      return;
    }

    final Invoice? existing = widget.invoice;
    final Invoice invoice = Invoice(
      id: existing?.id ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      number: existing?.number ?? '',
      customer: customer,
      phone: _phone.text.trim(),
      date: _date,
      dueDate: _dueDate,
      items: items,
      discountPct: _discountPct,
      vatPct: _vatPct,
      notes: _notes.text.trim(),
      paid: _paid,
      isFavorite: existing?.isFavorite ?? false,
    );
    await widget.onSave(invoice);
    if (mounted) Navigator.of(context).pop();
  }

  Widget _dateField(String label, DateTime? value, VoidCallback onTap,
      {VoidCallback? onClear}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: premiumCard(radius: 18),
        child: Row(
          children: <Widget>[
            Icon(Icons.calendar_today_outlined,
                color: kGold, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(label,
                      style:
                          TextStyle(color: kMuted, fontSize: 12)),
                  Text(value == null ? 'Not set' : fmtDate(value),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
            ),
            if (onClear != null && value != null)
              GestureDetector(
                onTap: onClear,
                child: Icon(Icons.close, color: kMuted, size: 18),
              ),
          ],
        ),
      ),
    );
  }

  Widget _totalRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Text(label,
              style: TextStyle(
                  color: bold ? kText : kMuted,
                  fontSize: bold ? 17 : 15,
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          const Spacer(),
          Text(value,
              style: TextStyle(
                  color: bold ? kGold : kText,
                  fontSize: bold ? 19 : 15,
                  fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool editing = widget.invoice != null;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        foregroundColor: kText,
        title: Text(editing ? 'Edit Invoice' : 'Create Invoice',
            style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: <Widget>[
          TextField(
            controller: _customer,
            textCapitalization: TextCapitalization.words,
            decoration: fieldDecoration('Customer name *'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: fieldDecoration('Customer phone (optional)'),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _dateField('Invoice date', _date, () => _pickDate(false)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _dateField(
                  'Due date',
                  _dueDate,
                  () => _pickDate(true),
                  onClear: () => setState(() => _dueDate = null),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          sectionTitle('Items'),
          ...List<Widget>.generate(_rows.length, (int index) {
            final _ItemRow row = _rows[index];
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: premiumCard(radius: 18),
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: row.name,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: fieldDecoration('Item / service')
                              .copyWith(fillColor: kCardAlt),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      if (_rows.length > 1)
                        IconButton(
                          onPressed: () => setState(() {
                            _rows.removeAt(index).dispose();
                          }),
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.redAccent),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: row.qty,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: fieldDecoration('Qty')
                              .copyWith(fillColor: kCardAlt),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: row.price,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: fieldDecoration('Unit price ₦')
                              .copyWith(fillColor: kCardAlt),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            money(row.total),
                            style: TextStyle(
                                fontWeight: FontWeight.bold, color: kGold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
          OutlinedButton.icon(
            onPressed: () => setState(() => _rows.add(_ItemRow())),
            icon: Icon(Icons.add, color: kGold),
            label: Text('Add item',
                style: TextStyle(color: kGold, fontWeight: FontWeight.bold)),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: kGold),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _discount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: fieldDecoration('Discount %'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _vat,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: fieldDecoration('VAT %'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: premiumCard(radius: 18),
            child: Column(
              children: <Widget>[
                _totalRow('Subtotal', money(_subtotal)),
                if (_discountPct > 0)
                  _totalRow('Discount', '-${money(_discountAmount)}'),
                if (_vatPct > 0) _totalRow('VAT', money(_vatAmount)),
                Divider(color: kBorder),
                _totalRow('Total', money(_total), bold: true),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _notes,
            maxLines: 3,
            decoration: fieldDecoration('Note (optional)',
                hint: 'e.g. Payment due within 7 days'),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: premiumCard(radius: 18),
            child: Row(
              children: <Widget>[
                const Text('Already paid?',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                statusChip(_paid),
                Switch(
                  value: _paid,
                  activeThumbColor: kGreen,
                  onChanged: (bool v) => setState(() => _paid = v),
                ),
              ],
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 14),
            Text(_error!,
                style: const TextStyle(
                    color: Colors.redAccent, fontWeight: FontWeight.bold)),
          ],
          const SizedBox(height: 22),
          SizedBox(
            height: 56,
            child: ElevatedButton(
              onPressed: _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: kGold,
                foregroundColor: kOnAccent,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: Text(editing ? 'Save Changes' : 'Save Invoice',
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Invoice detail (receipt preview + actions)
// ---------------------------------------------------------------------------

class InvoiceDetailScreen extends StatefulWidget {
  const InvoiceDetailScreen({
    super.key,
    required this.invoice,
    required this.profile,
    required this.onSave,
    required this.onDelete,
    required this.onTogglePaid,
    required this.onToggleFavorite,
  });

  final Invoice invoice;
  final BusinessProfile profile;
  final Future<void> Function(Invoice) onSave;
  final Future<void> Function(Invoice) onDelete;
  final Future<void> Function(Invoice) onTogglePaid;
  final Future<void> Function(Invoice) onToggleFavorite;

  @override
  State<InvoiceDetailScreen> createState() => _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends State<InvoiceDetailScreen> {
  late Invoice _invoice;

  @override
  void initState() {
    super.initState();
    _invoice = widget.invoice;
  }

  BusinessProfile get _profile => widget.profile;

  String _shareText() {
    final StringBuffer b = StringBuffer();
    b.writeln('*INVOICE ${_invoice.number}*');
    b.writeln(_profile.displayName);
    if (_profile.phone.isNotEmpty) b.writeln(_profile.phone);
    b.writeln('');
    b.writeln('Billed to: ${_invoice.customer}');
    b.writeln('Date: ${fmtDate(_invoice.date)}');
    if (_invoice.dueDate != null) {
      b.writeln('Due: ${fmtDate(_invoice.dueDate!)}');
    }
    b.writeln('--------------------------');
    for (final InvoiceItem item in _invoice.items) {
      b.writeln(
          '${item.name}  x${_num(item.qty)}  —  ${money(item.total)}');
    }
    b.writeln('--------------------------');
    b.writeln('Subtotal: ${money(_invoice.subtotal)}');
    if (_invoice.discountPct > 0) {
      b.writeln('Discount: -${money(_invoice.discountAmount)}');
    }
    if (_invoice.vatPct > 0) {
      b.writeln('VAT: ${money(_invoice.vatAmount)}');
    }
    b.writeln('*Total: ${money(_invoice.total)}*');
    b.writeln('Status: ${_invoice.paid ? 'PAID' : 'UNPAID'}');
    if (_profile.hasBank) {
      b.writeln('');
      b.writeln('Payment details:');
      b.writeln(_profile.bankText);
    }
    if (_invoice.notes.isNotEmpty) {
      b.writeln('');
      b.writeln(_invoice.notes);
    }
    b.writeln('');
    b.writeln('Powered by Invoxa by GEM');
    return b.toString();
  }

  String _num(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  Future<void> _sharePdf() async {
    final pw.Document doc = pw.Document();
    final PdfColor gold = PdfColor.fromInt(kAccent.toARGB32());
    const PdfColor dark = PdfColor.fromInt(0xFF101010);
    const PdfColor grey = PdfColor.fromInt(0xFF666666);
    const PdfColor lightGrey = PdfColor.fromInt(0xFFF5F5F5);

    pw.Widget row(String label, String value, {bool bold = false}) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: <pw.Widget>[
            pw.Text(label,
                style: pw.TextStyle(
                    fontSize: bold ? 14 : 12,
                    color: bold ? dark : grey,
                    fontWeight:
                        bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
            pw.Text(value,
                style: pw.TextStyle(
                    fontSize: bold ? 14 : 12,
                    color: dark,
                    fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );
    }

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: <pw.Widget>[
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: <pw.Widget>[
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: <pw.Widget>[
                      if (_profile.logoBytes != null) ...<pw.Widget>[
                        pw.Image(
                          pw.MemoryImage(_profile.logoBytes!),
                          width: 110,
                          height: 64,
                          fit: pw.BoxFit.contain,
                        ),
                        pw.SizedBox(height: 8),
                      ],
                      pw.Text(_profile.displayName,
                          style: pw.TextStyle(
                              fontSize: 20, fontWeight: pw.FontWeight.bold)),
                      if (_profile.address.isNotEmpty)
                        pw.Text(_profile.address,
                            style: const pw.TextStyle(
                                fontSize: 11, color: grey)),
                      if (_profile.phone.isNotEmpty)
                        pw.Text(_profile.phone,
                            style: const pw.TextStyle(
                                fontSize: 11, color: grey)),
                      if (_profile.email.isNotEmpty)
                        pw.Text(_profile.email,
                            style: const pw.TextStyle(
                                fontSize: 11, color: grey)),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: <pw.Widget>[
                      pw.Text('INVOICE',
                          style: pw.TextStyle(
                              fontSize: 24,
                              fontWeight: pw.FontWeight.bold,
                              color: gold)),
                      pw.Text(_invoice.number,
                          style: const pw.TextStyle(fontSize: 12)),
                      pw.Text('Date: ${fmtDate(_invoice.date)}',
                          style: const pw.TextStyle(
                              fontSize: 11, color: grey)),
                      if (_invoice.dueDate != null)
                        pw.Text('Due: ${fmtDate(_invoice.dueDate!)}',
                            style: const pw.TextStyle(
                                fontSize: 11, color: grey)),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 24),
              pw.Text('BILLED TO',
                  style: pw.TextStyle(
                      fontSize: 10,
                      color: grey,
                      fontWeight: pw.FontWeight.bold)),
              pw.Text(_invoice.customer,
                  style: pw.TextStyle(
                      fontSize: 15, fontWeight: pw.FontWeight.bold)),
              if (_invoice.phone.isNotEmpty)
                pw.Text(_invoice.phone,
                    style: const pw.TextStyle(fontSize: 11, color: grey)),
              pw.SizedBox(height: 20),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                decoration: const pw.BoxDecoration(color: dark),
                child: pw.Row(
                  children: <pw.Widget>[
                    pw.Expanded(
                      flex: 5,
                      child: pw.Text('Item',
                          style: pw.TextStyle(
                              color: PdfColors.white,
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 11)),
                    ),
                    pw.Expanded(
                      child: pw.Text('Qty',
                          style: pw.TextStyle(
                              color: PdfColors.white,
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 11)),
                    ),
                    pw.Expanded(
                      flex: 2,
                      child: pw.Text('Price',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              color: PdfColors.white,
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 11)),
                    ),
                    pw.Expanded(
                      flex: 2,
                      child: pw.Text('Amount',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                              color: PdfColors.white,
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 11)),
                    ),
                  ],
                ),
              ),
              ..._invoice.items.map((InvoiceItem item) => pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        bottom: pw.BorderSide(color: lightGrey),
                      ),
                    ),
                    child: pw.Row(
                      children: <pw.Widget>[
                        pw.Expanded(
                            flex: 5,
                            child: pw.Text(item.name,
                                style: const pw.TextStyle(fontSize: 12))),
                        pw.Expanded(
                            child: pw.Text(_num(item.qty),
                                style: const pw.TextStyle(fontSize: 12))),
                        pw.Expanded(
                          flex: 2,
                          child: pw.Text(moneyPdf(item.price),
                              textAlign: pw.TextAlign.right,
                              style: const pw.TextStyle(fontSize: 12)),
                        ),
                        pw.Expanded(
                          flex: 2,
                          child: pw.Text(moneyPdf(item.total),
                              textAlign: pw.TextAlign.right,
                              style: pw.TextStyle(
                                  fontSize: 12,
                                  fontWeight: pw.FontWeight.bold)),
                        ),
                      ],
                    ),
                  )),
              pw.SizedBox(height: 16),
              pw.Row(
                children: <pw.Widget>[
                  pw.Spacer(),
                  pw.SizedBox(
                    width: 220,
                    child: pw.Column(
                      children: <pw.Widget>[
                        row('Subtotal', moneyPdf(_invoice.subtotal)),
                        if (_invoice.discountPct > 0)
                          row('Discount',
                              '-${moneyPdf(_invoice.discountAmount)}'),
                        if (_invoice.vatPct > 0)
                          row('VAT', moneyPdf(_invoice.vatAmount)),
                        pw.Divider(color: gold, thickness: 1.5),
                        row('Total', moneyPdf(_invoice.total), bold: true),
                        row('Status', _invoice.paid ? 'PAID' : 'UNPAID'),
                      ],
                    ),
                  ),
                ],
              ),
              if (_profile.hasBank) ...<pw.Widget>[
                pw.SizedBox(height: 20),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(14),
                  decoration: pw.BoxDecoration(
                    color: lightGrey,
                    borderRadius: pw.BorderRadius.circular(10),
                    border: pw.Border.all(color: gold),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: <pw.Widget>[
                      pw.Text('Payment details',
                          style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold, fontSize: 12)),
                      pw.SizedBox(height: 4),
                      pw.Text(_profile.bankText,
                          style: const pw.TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ],
              if (_invoice.notes.isNotEmpty) ...<pw.Widget>[
                pw.SizedBox(height: 16),
                pw.Text(_invoice.notes,
                    style: const pw.TextStyle(fontSize: 11, color: grey)),
              ],
              pw.Spacer(),
              pw.Center(
                child: pw.Text('Powered by Invoxa by GEM',
                    style: const pw.TextStyle(fontSize: 10, color: grey)),
              ),
            ],
          );
        },
      ),
    );

    await Printing.sharePdf(
      bytes: await doc.save(),
      filename: 'Invoice-${_invoice.number}.pdf',
    );
  }

  Future<void> _confirmDelete() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Delete invoice?'),
        content: Text(
            '${_invoice.number} for ${_invoice.customer} will be deleted permanently.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel', style: TextStyle(color: kMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.onDelete(_invoice);
      if (mounted) Navigator.of(context).pop();
    }
  }

  void _edit() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => InvoiceEditorScreen(
          invoice: _invoice,
          onSave: (Invoice updated) async {
            await widget.onSave(updated);
            if (mounted) setState(() => _invoice = updated);
          },
        ),
      ),
    );
  }

  Widget _receiptRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Text(label,
              style: TextStyle(
                  color: bold ? Colors.black : Colors.black54,
                  fontSize: bold ? 17 : 14,
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          const Spacer(),
          Text(value,
              style: TextStyle(
                  color: Colors.black,
                  fontSize: bold ? 18 : 14,
                  fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Invoice inv = _invoice;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        foregroundColor: kText,
        title: Text(inv.number,
            style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: <Widget>[
          IconButton(
            onPressed: () async {
              await widget.onToggleFavorite(inv);
              if (mounted) setState(() {});
            },
            tooltip:
                inv.isFavorite ? 'Remove from favorites' : 'Add to favorites',
            icon: Icon(
              inv.isFavorite ? Icons.star : Icons.star_border,
              color: inv.isFavorite ? kGold : kMuted,
            ),
          ),
          IconButton(
            onPressed: _edit,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            onPressed: _confirmDelete,
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: <Widget>[
          // Receipt card
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[Colors.white, Color(0xFFFFFBF0)],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: kGold.withValues(alpha: 0.45)),
              boxShadow: premiumShadow(kGold),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (_profile.logoBytes != null) ...<Widget>[
                      Image.memory(
                        _profile.logoBytes!,
                        width: 64,
                        height: 64,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(_profile.displayName,
                              style: const TextStyle(
                                  color: Colors.black,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold)),
                          if (_profile.address.isNotEmpty)
                            Text(_profile.address,
                                style: const TextStyle(
                                    color: Colors.black54, fontSize: 12)),
                          if (_profile.phone.isNotEmpty)
                            Text(_profile.phone,
                                style: const TextStyle(
                                    color: Colors.black54, fontSize: 12)),
                          if (_profile.email.isNotEmpty)
                            Text(_profile.email,
                                style: const TextStyle(
                                    color: Colors.black54, fontSize: 12)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text('INVOICE',
                            style: TextStyle(
                                color: shade(kGold, -0.08),
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.2)),
                        Text(inv.number,
                            style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold)),
                        Text(fmtDate(inv.date),
                            style: const TextStyle(
                                color: Colors.black54, fontSize: 12)),
                        if (inv.dueDate != null)
                          Text('Due ${fmtDate(inv.dueDate!)}',
                              style: const TextStyle(
                                  color: Colors.black54, fontSize: 12)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text('BILLED TO',
                    style: TextStyle(
                        color: Colors.black45,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1)),
                Text(inv.customer,
                    style: const TextStyle(
                        color: Colors.black,
                        fontSize: 16,
                        fontWeight: FontWeight.bold)),
                if (inv.phone.isNotEmpty)
                  Text(inv.phone,
                      style: const TextStyle(
                          color: Colors.black54, fontSize: 12)),
                const SizedBox(height: 16),
                Divider(color: kGold, thickness: 2),
                ...inv.items.map((InvoiceItem item) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            flex: 5,
                            child: Text(item.name,
                                style: const TextStyle(
                                    color: Colors.black, fontSize: 14)),
                          ),
                          Expanded(
                            child: Text('x${_num(item.qty)}',
                                style: const TextStyle(
                                    color: Colors.black54, fontSize: 13)),
                          ),
                          Expanded(
                            flex: 3,
                            child: Text(money(item.price),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                    color: Colors.black54, fontSize: 13)),
                          ),
                          Expanded(
                            flex: 3,
                            child: Text(money(item.total),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    )),
                const Divider(color: Colors.black12),
                _receiptRow('Subtotal', money(inv.subtotal)),
                if (inv.discountPct > 0)
                  _receiptRow('Discount', '-${money(inv.discountAmount)}'),
                if (inv.vatPct > 0)
                  _receiptRow('VAT', money(inv.vatAmount)),
                _receiptRow('Total', money(inv.total), bold: true),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    const Text('Status',
                        style: TextStyle(color: Colors.black54)),
                    const Spacer(),
                    statusChip(inv.paid),
                  ],
                ),
                if (_profile.hasBank) ...<Widget>[
                  const SizedBox(height: 18),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF7F3E8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: kGold),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Payment details',
                            style: TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        Text(_profile.bankText,
                            style: const TextStyle(
                                color: Colors.black87, fontSize: 13)),
                      ],
                    ),
                  ),
                ],
                if (inv.notes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(inv.notes,
                      style: const TextStyle(
                          color: Colors.black54, fontSize: 13)),
                ],
                const SizedBox(height: 20),
                const Center(
                  child: Text('Powered by Invoxa by GEM',
                      style:
                          TextStyle(color: Colors.black38, fontSize: 11)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 56,
            child: ElevatedButton.icon(
              onPressed: _sharePdf,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Share PDF',
                  style:
                      TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: kGold,
                foregroundColor: kOnAccent,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Share.share(_shareText(),
                      subject: 'Invoice ${inv.number}'),
                  icon: Icon(Icons.share_outlined, color: kGold),
                  label: Text('Share text', style: TextStyle(color: kText)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: kBorder),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _profile.hasBank
                      ? () async {
                          await Clipboard.setData(
                              ClipboardData(text: _profile.bankText));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Bank details copied')),
                            );
                          }
                        }
                      : null,
                  icon: Icon(Icons.copy_outlined, color: kGold),
                  label: Text('Copy bank', style: TextStyle(color: kText)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: kBorder),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: () async {
                await widget.onTogglePaid(inv);
                if (mounted) setState(() {});
              },
              icon: Icon(inv.paid
                  ? Icons.undo_outlined
                  : Icons.check_circle_outline),
              label: Text(inv.paid ? 'Mark as Unpaid' : 'Mark as Paid',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: inv.paid ? kCardAlt : kGreen,
                foregroundColor: inv.paid ? kText : Colors.black,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
