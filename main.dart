import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:just_audio/just_audio.dart';

// ═══════════════════════════════════════════
// DATABASE
// ═══════════════════════════════════════════
class AppDB {
  static Database? _db;
  static Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await openDatabase(
      p.join(await getDatabasesPath(), 'mysafe_v5.db'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
            'CREATE TABLE contacts(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, phone TEXT NOT NULL)');
        await db.execute(
            'CREATE TABLE profile(id INTEGER PRIMARY KEY, full_name TEXT, age TEXT, dob TEXT, address TEXT, phone TEXT, medical_info TEXT)');
      },
    );
    return _db!;
  }
}

// ═══════════════════════════════════════════
// MODEL
// ═══════════════════════════════════════════
class Contact {
  final int? id;
  final String name;
  final String phone;
  Contact({this.id, required this.name, required this.phone});
  Map<String, dynamic> toMap() => {'name': name, 'phone': phone};
  factory Contact.fromMap(Map<String, dynamic> m) => Contact(
      id: m['id'] as int?,
      name: m['name'] as String,
      phone: m['phone'] as String);
}

// ═══════════════════════════════════════════
// CONTACT REPOSITORY
// ═══════════════════════════════════════════
class ContactRepo {
  static Future<List<Contact>> getAll() async {
    final db = await AppDB.db;
    final rows = await db.query('contacts', orderBy: 'name ASC');
    return rows.map(Contact.fromMap).toList();
  }

  static Future<void> add(Contact c) async {
    final db = await AppDB.db;
    await db.insert('contacts', c.toMap());
  }

  static Future<void> delete(int id) async {
    final db = await AppDB.db;
    await db.delete('contacts', where: 'id = ?', whereArgs: [id]);
  }
}

// ═══════════════════════════════════════════
// LOCATION HELPER
// ═══════════════════════════════════════════
class LocationHelper {
  static Future<String> getLink() async {
    try {
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 8));
      return 'https://maps.google.com/?q=${pos.latitude},${pos.longitude}';
    } catch (e) {
      return 'https://maps.google.com';
    }
  }
}

// ═══════════════════════════════════════════
// SMS HELPER
// Opens native SMS app with number and message
// This is the ONLY method that works on all phones
// ═══════════════════════════════════════════
class SmsHelper {
  static String cleanPhone(String phone) {
    // Remove all spaces, dashes, brackets
    String s = phone.trim();
    s = s.replaceAll(' ', '');
    s = s.replaceAll('-', '');
    s = s.replaceAll('(', '');
    s = s.replaceAll(')', '');
    s = s.replaceAll('.', '');
    // Add India country code if missing
    if (!s.startsWith('+')) {
      if (s.startsWith('0')) {
        s = '+91' + s.substring(1);
      } else if (s.length == 10) {
        s = '+91' + s;
      }
    }
    return s;
  }

  static Future<void> sendToContact(String phone, String message) async {
    final clean = cleanPhone(phone);

    // Remove emojis and special chars that break OPPO SMS pre-fill
    final safeMsg = message
        .replaceAll('🚨', '[EMERGENCY]')
        .replaceAll('\n\n', ' | ')
        .replaceAll('\n', ' ');

    // Method 1: Standard encoding
    try {
      final uri = Uri(
        scheme: 'sms',
        path: clean,
        queryParameters: {'body': safeMsg},
      );
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (e) {
      debugPrint('SMS method1 error: $e');
    }

    // Method 2: Manual URL build
    try {
      final encoded = safeMsg
          .replaceAll(' ', '%20')
          .replaceAll(':', '%3A')
          .replaceAll('/', '%2F')
          .replaceAll('?', '%3F')
          .replaceAll('=', '%3D')
          .replaceAll('&', '%26')
          .replaceAll('#', '%23')
          .replaceAll('|', '%7C')
          .replaceAll('[', '%5B')
          .replaceAll(']', '%5D');
      final uri = Uri.parse('sms:$clean?body=$encoded');
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (e) {
      debugPrint('SMS method2 error: $e');
    }

    // Method 3: Just open SMS with number, no pre-fill
    try {
      await launchUrl(Uri.parse('sms:$clean'),
          mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('SMS method3 error: $e');
    }
  }
}

// ═══════════════════════════════════════════
// WHATSAPP HELPER
// ═══════════════════════════════════════════
class WhatsAppHelper {
  static Future<void> send(String phone, String message) async {
    String clean = phone
        .trim()
        .replaceAll(' ', '')
        .replaceAll('-', '')
        .replaceAll('(', '')
        .replaceAll(')', '')
        .replaceAll('+', '');
    if (clean.startsWith('0')) clean = '91' + clean.substring(1);
    if (clean.length == 10) clean = '91' + clean;

    final encoded = Uri.encodeComponent(message);
    final url = 'https://wa.me/$clean?text=$encoded';
    try {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('WhatsApp error: $e');
    }
  }
}

// ═══════════════════════════════════════════
// SOS PROVIDER
// ═══════════════════════════════════════════
enum SosState { idle, loading, sent, error }

class SosNotifier extends StateNotifier<SosState> {
  String statusMsg = 'Protected & Ready';
  SosNotifier() : super(SosState.idle);

  Future<void> trigger(BuildContext context) async {
    state = SosState.loading;
    statusMsg = 'Getting your location...';

    try {
      final contacts = await ContactRepo.getAll();

      if (contacts.isEmpty) {
        statusMsg = 'Add emergency contacts first!';
        state = SosState.error;
        await Future.delayed(const Duration(seconds: 3));
        statusMsg = 'Protected & Ready';
        state = SosState.idle;
        return;
      }

      final link = await LocationHelper.getLink();
      // Simple plain text message - works on ALL phones including OPPO
      final message = 'EMERGENCY! I am in danger! '
          'Help me immediately! '
          'My location: $link '
          '| Nan aapathil irukkiren! '
          'Utanadi utavi thaevai! '
          'En iruppidam: $link';

      statusMsg = 'Opening SMS for ${contacts.length} contact(s)...';
      state = SosState.loading;

      // Show dialog to guide user
      if (context.mounted) {
        _showSosDialog(context, contacts, message, link);
      }

      statusMsg = '✓ SMS opened! Tap SEND for each contact.';
      state = SosState.sent;
    } catch (e) {
      statusMsg = 'Error. Please try again.';
      state = SosState.error;
    }

    await Future.delayed(const Duration(seconds: 5));
    statusMsg = 'Protected & Ready';
    state = SosState.idle;
  }

  void _showSosDialog(BuildContext context, List<Contact> contacts,
      String message, String link) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _SosContactDialog(
        contacts: contacts,
        message: message,
        link: link,
      ),
    );
  }
}

final sosProvider =
    StateNotifierProvider<SosNotifier, SosState>((_) => SosNotifier());

// ═══════════════════════════════════════════
// SOS CONTACT DIALOG
// Shows all contacts one by one — user taps
// Send SMS or WhatsApp for each
// ═══════════════════════════════════════════
class _SosContactDialog extends StatefulWidget {
  final List<Contact> contacts;
  final String message;
  final String link;
  const _SosContactDialog({
    required this.contacts,
    required this.message,
    required this.link,
  });
  @override
  State<_SosContactDialog> createState() => _SosContactDialogState();
}

class _SosContactDialogState extends State<_SosContactDialog> {
  int _current = 0;
  final Set<int> _sent = {};

  @override
  Widget build(BuildContext context) {
    final contact = widget.contacts[_current];
    final allDone = _sent.length == widget.contacts.length;

    return Dialog(
      backgroundColor: const Color(0xFF16162A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kRed.withOpacity(0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.warning_amber_rounded,
                  color: kRed, size: 32),
            ),
            const SizedBox(height: 12),
            const Text('SOS ALERT',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2)),
            const SizedBox(height: 4),
            Text(
              'Contact ${_current + 1} of ${widget.contacts.length}',
              style:
                  TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 12),
            ),
            const SizedBox(height: 16),

            // Contact card
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withOpacity(0.1)),
              ),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [kRed, kDarkRed]),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Text(contact.name[0].toUpperCase(),
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 18)),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(contact.name,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 15)),
                    Text(contact.phone,
                        style: TextStyle(
                            color: Colors.white.withOpacity(0.5),
                            fontSize: 13)),
                  ],
                ),
                const Spacer(),
                if (_sent.contains(_current))
                  const Icon(Icons.check_circle, color: Colors.green, size: 22),
              ]),
            ),
            const SizedBox(height: 16),

            // SMS Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () async {
                  await SmsHelper.sendToContact(contact.phone, widget.message);
                  setState(() => _sent.add(_current));
                },
                icon: const Icon(Icons.sms, size: 18),
                label: const Text('Send SMS',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kRed,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 8),

            // WhatsApp Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () async {
                  await WhatsAppHelper.send(contact.phone, widget.message);
                  setState(() => _sent.add(_current));
                },
                icon: const Icon(Icons.chat, size: 18),
                label: const Text('Send WhatsApp',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Navigation buttons
            if (allDone)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('✓ All Alerts Sent — Done',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
              )
            else
              Row(children: [
                if (_current > 0)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(() => _current--),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white54,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('← Back'),
                    ),
                  ),
                if (_current > 0) const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _current < widget.contacts.length - 1
                        ? () => setState(() => _current++)
                        : () => Navigator.pop(context),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white.withOpacity(0.1),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: Text(
                      _current < widget.contacts.length - 1
                          ? 'Next Contact →'
                          : 'Close',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ]),

            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel Emergency',
                  style: TextStyle(
                      color: Colors.white.withOpacity(0.3), fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// MAIN
// ═══════════════════════════════════════════
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  await [
    Permission.sms,
    Permission.location,
    Permission.contacts,
    Permission.phone
  ].request();
  runApp(const ProviderScope(child: MySafeApp()));
}

// ═══════════════════════════════════════════
// COLORS
// ═══════════════════════════════════════════
const kRed = Color(0xFFDC143C);
const kDarkRed = Color(0xFF9B0E28);
const kGold = Color(0xFFFFB800);
const kBlue = Color(0xFF0077B6);
const kDark = Color(0xFF080810);
const kDark2 = Color(0xFF10101C);
const kCard = Color(0xFF16162A);

// ═══════════════════════════════════════════
// APP
// ═══════════════════════════════════════════
class MySafeApp extends StatelessWidget {
  const MySafeApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MySafe',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: kDark,
        colorScheme: const ColorScheme.dark(
            primary: kRed, secondary: kBlue, surface: kDark2),
      ),
      home: const SplashScreen(),
    );
  }
}

// ═══════════════════════════════════════════
// SPLASH SCREEN
// ═══════════════════════════════════════════
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade, _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1400));
    _fade = Tween(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeIn));
    _scale = Tween(begin: 0.6, end: 1.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.elasticOut));
    _ctrl.forward();
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted)
        Navigator.pushReplacement(
            context, MaterialPageRoute(builder: (_) => const HomeScreen()));
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kDark,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment.center,
            radius: 1.2,
            colors: [Color(0xFF1A1200), Color(0xFF0A0A10), Color(0xFF050510)],
          ),
        ),
        child: Center(
          child: FadeTransition(
            opacity: _fade,
            child: ScaleTransition(
              scale: _scale,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: kGold,
                      boxShadow: [
                        BoxShadow(
                            color: kGold.withOpacity(0.6),
                            blurRadius: 50,
                            spreadRadius: 15),
                        BoxShadow(
                            color: kGold.withOpacity(0.3),
                            blurRadius: 90,
                            spreadRadius: 30),
                      ],
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/images/logo.png',
                        width: 140,
                        height: 140,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(Icons.shield,
                            color: Colors.white, size: 70),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  const Text('MySafe',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 42,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 4,
                      )),
                  const SizedBox(height: 8),
                  Text('Your Safety, One Tap Away',
                      style: TextStyle(
                        color: kGold.withOpacity(0.8),
                        fontSize: 14,
                        letterSpacing: 2,
                      )),
                  const SizedBox(height: 56),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(
                        color: kGold.withOpacity(0.7), strokeWidth: 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// HOME SCREEN
// ═══════════════════════════════════════════
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sos = ref.watch(sosProvider);
    final notifier = ref.read(sosProvider.notifier);

    return Scaffold(
      backgroundColor: kDark,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF120A00), kDark, kDark2],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: kGold,
                          boxShadow: [
                            BoxShadow(
                                color: kGold.withOpacity(0.5),
                                blurRadius: 12,
                                spreadRadius: 2)
                          ],
                        ),
                        child: ClipOval(
                          child: Image.asset('assets/images/logo.png',
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Icon(
                                  Icons.shield,
                                  color: Colors.white,
                                  size: 24)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text('MySafe',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                          )),
                    ]),
                    GestureDetector(
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const ProfileScreen())),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                              colors: [kBlue, Color(0xFF005080)]),
                          boxShadow: [
                            BoxShadow(
                                color: kBlue.withOpacity(0.4), blurRadius: 12)
                          ],
                        ),
                        child: const Icon(Icons.person,
                            color: Colors.white, size: 24),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                margin: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: sos == SosState.sent
                      ? Colors.green.withOpacity(0.12)
                      : sos == SosState.error
                          ? kRed.withOpacity(0.12)
                          : Colors.white.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: sos == SosState.sent
                        ? Colors.green.withOpacity(0.4)
                        : sos == SosState.error
                            ? kRed.withOpacity(0.4)
                            : Colors.white.withOpacity(0.08),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      sos == SosState.loading
                          ? Icons.send
                          : sos == SosState.sent
                              ? Icons.check_circle
                              : sos == SosState.error
                                  ? Icons.warning_amber
                                  : Icons.security,
                      color: sos == SosState.sent
                          ? Colors.green
                          : sos == SosState.error
                              ? Colors.orange
                              : Colors.white38,
                      size: 15,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        sos == SosState.idle
                            ? 'Protected & Ready'
                            : notifier.statusMsg,
                        style: TextStyle(
                          color: sos == SosState.sent
                              ? Colors.green
                              : sos == SosState.error
                                  ? Colors.orange
                                  : Colors.white38,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(child: _SosButton(state: sos, ref: ref)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: _ActionCard(
                        icon: Icons.contacts_rounded,
                        label: 'Emergency\nContacts',
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0077B6), Color(0xFF004A72)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        glow: kBlue,
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const ContactsScreen())),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _ActionCard(
                        icon: Icons.local_police_rounded,
                        label: 'Fake Police\nCall',
                        gradient: const LinearGradient(
                          colors: [Color(0xFF252540), Color(0xFF12122A)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        glow: Colors.deepPurple,
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const FakeCallScreen())),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// SOS BUTTON
// ═══════════════════════════════════════════
class _SosButton extends StatefulWidget {
  final SosState state;
  final WidgetRef ref;
  const _SosButton({required this.state, required this.ref});
  @override
  State<_SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<_SosButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1000))
      ..repeat(reverse: true);
    _pulse = Tween(begin: 1.0, end: 1.07)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loading = widget.state == SosState.loading;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) => Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 260 + _ctrl.value * 16,
            height: 260 + _ctrl.value * 16,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: kRed.withOpacity(0.08 + _ctrl.value * 0.06), width: 1),
            ),
          ),
          Container(
            width: 230 + _ctrl.value * 8,
            height: 230 + _ctrl.value * 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: kRed.withOpacity(0.15 + _ctrl.value * 0.1),
                  width: 1.5),
            ),
          ),
          Container(
            width: 206,
            height: 206,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: kRed.withOpacity(0.25 + _ctrl.value * 0.15), width: 2),
            ),
          ),
          child!,
        ],
      ),
      child: ScaleTransition(
        scale: _pulse,
        child: GestureDetector(
          onTap: loading
              ? null
              : () {
                  HapticFeedback.heavyImpact();
                  widget.ref.read(sosProvider.notifier).trigger(context);
                },
          child: Container(
            width: 186,
            height: 186,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFF3060), kRed, kDarkRed, Color(0xFF6B0020)],
              ),
              boxShadow: [
                BoxShadow(
                    color: kRed.withOpacity(0.7),
                    blurRadius: 50,
                    spreadRadius: 8),
                BoxShadow(
                    color: kRed.withOpacity(0.35),
                    blurRadius: 90,
                    spreadRadius: 20),
              ],
            ),
            child: loading
                ? const Center(
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 3))
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          color: Colors.white, size: 52),
                      const SizedBox(height: 2),
                      const Text('SOS',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 8,
                          )),
                      Text('TAP TO ALERT',
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.65),
                            fontSize: 9,
                            letterSpacing: 2.5,
                          )),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// ACTION CARD
// ═══════════════════════════════════════════
class _ActionCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final LinearGradient gradient;
  final Color glow;
  final VoidCallback onTap;

  const _ActionCard({
    required this.icon,
    required this.label,
    required this.gradient,
    required this.glow,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
                color: glow.withOpacity(0.3), blurRadius: 18, spreadRadius: 1)
          ],
          border: Border.all(color: glow.withOpacity(0.25), width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 14),
            Text(label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                )),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// CONTACTS SCREEN
// ═══════════════════════════════════════════
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});
  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  List<Contact> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final c = await ContactRepo.getAll();
    if (mounted)
      setState(() {
        _list = c;
        _loading = false;
      });
  }

  Future<void> _add() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add Emergency Contact',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 18),
              TextField(
                controller: name,
                keyboardType: TextInputType.name,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco('Full Name'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                style: const TextStyle(color: Colors.white),
                decoration: _inputDeco('Phone e.g. 9876543210'),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: kGold.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: kGold.withOpacity(0.3)),
                ),
                child: const Row(children: [
                  Icon(Icons.info_outline, color: kGold, size: 14),
                  SizedBox(width: 8),
                  Flexible(
                      child: Text(
                    'Enter 10 digit number. Country code +91 added automatically.',
                    style: TextStyle(color: kGold, fontSize: 11),
                  )),
                ]),
              ),
              const SizedBox(height: 20),
              Row(children: [
                Expanded(
                    child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel',
                      style: TextStyle(color: Colors.white38)),
                )),
                const SizedBox(width: 10),
                Expanded(
                    child: ElevatedButton(
                  onPressed: () async {
                    if (name.text.isNotEmpty && phone.text.isNotEmpty) {
                      await ContactRepo.add(Contact(
                          name: name.text.trim(), phone: phone.text.trim()));
                      if (ctx.mounted) Navigator.pop(ctx);
                      _load();
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kRed,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Save',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w700)),
                )),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Colors.white30, fontSize: 13),
        filled: true,
        fillColor: Colors.white.withOpacity(0.07),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: kRed, width: 1.5)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kDark,
      appBar: AppBar(
        backgroundColor: kDark2,
        elevation: 0,
        leading: IconButton(
            icon:
                const Icon(Icons.arrow_back_ios, color: Colors.white, size: 20),
            onPressed: () => Navigator.pop(context)),
        title: const Text('Emergency Contacts',
            style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 17)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: GestureDetector(
              onTap: _add,
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: kRed, borderRadius: BorderRadius.circular(10)),
                child:
                    const Icon(Icons.person_add, color: Colors.white, size: 18),
              ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kRed))
          : _list.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(26),
                        decoration: BoxDecoration(
                            color: kRed.withOpacity(0.1),
                            shape: BoxShape.circle),
                        child: const Icon(Icons.contacts_rounded,
                            size: 58, color: kRed),
                      ),
                      const SizedBox(height: 18),
                      const Text('No contacts added yet',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text('Tap + to add emergency contacts',
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.45),
                              fontSize: 13)),
                      const SizedBox(height: 28),
                      ElevatedButton.icon(
                        onPressed: _add,
                        icon: const Icon(Icons.person_add, size: 18),
                        label: const Text('Add Contact'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: kRed,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 13),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _list.length,
                  itemBuilder: (_, i) {
                    final c = _list[i];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: kCard,
                        borderRadius: BorderRadius.circular(16),
                        border:
                            Border.all(color: Colors.white.withOpacity(0.07)),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            gradient:
                                const LinearGradient(colors: [kRed, kDarkRed]),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Text(c.name[0].toUpperCase(),
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 18)),
                          ),
                        ),
                        title: Text(c.name,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 15)),
                        subtitle: Text(c.phone,
                            style: TextStyle(
                                color: Colors.white.withOpacity(0.45),
                                fontSize: 12)),
                        trailing: GestureDetector(
                          onTap: () async {
                            await ContactRepo.delete(c.id!);
                            _load();
                          },
                          child: Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                                color: kRed.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(8)),
                            child: const Icon(Icons.delete_outline,
                                color: kRed, size: 18),
                          ),
                        ),
                      ),
                    );
                  }),
    );
  }
}

// ═══════════════════════════════════════════
// PROFILE SCREEN
// ═══════════════════════════════════════════
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _n = TextEditingController();
  final _a = TextEditingController();
  final _d = TextEditingController();
  final _addr = TextEditingController();
  final _ph = TextEditingController();
  final _m = TextEditingController();
  bool _loading = true, _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await AppDB.db;
    final rows = await db.query('profile', where: 'id = 1');
    if (rows.isNotEmpty) {
      final r = rows.first;
      _n.text = r['full_name']?.toString() ?? '';
      _a.text = r['age']?.toString() ?? '';
      _d.text = r['dob']?.toString() ?? '';
      _addr.text = r['address']?.toString() ?? '';
      _ph.text = r['phone']?.toString() ?? '';
      _m.text = r['medical_info']?.toString() ?? '';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final db = await AppDB.db;
    final data = {
      'id': 1,
      'full_name': _n.text.trim(),
      'age': _a.text.trim(),
      'dob': _d.text.trim(),
      'address': _addr.text.trim(),
      'phone': _ph.text.trim(),
      'medical_info': _m.text.trim(),
    };
    final rows = await db.query('profile', where: 'id = 1');
    if (rows.isEmpty) {
      await db.insert('profile', data);
    } else {
      await db.update('profile', data, where: 'id = 1');
    }
    setState(() => _saving = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Profile saved!'),
        backgroundColor: Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ));
    }
  }

  @override
  void dispose() {
    _n.dispose();
    _a.dispose();
    _d.dispose();
    _addr.dispose();
    _ph.dispose();
    _m.dispose();
    super.dispose();
  }

  Widget _field(String label, TextEditingController c,
      {TextInputType t = TextInputType.text, int lines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  color: Colors.white.withOpacity(0.55),
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: c,
            keyboardType: t,
            maxLines: lines,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              filled: true,
              fillColor: Colors.white.withOpacity(0.06),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: kRed, width: 1.5)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kDark,
      appBar: AppBar(
        backgroundColor: kDark2,
        elevation: 0,
        leading: IconButton(
            icon:
                const Icon(Icons.arrow_back_ios, color: Colors.white, size: 20),
            onPressed: () => Navigator.pop(context)),
        title: const Text('My Profile',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kRed))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          colors: [kRed, kDarkRed],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                            color: kRed.withOpacity(0.4),
                            blurRadius: 20,
                            spreadRadius: 5)
                      ],
                    ),
                    child:
                        const Icon(Icons.person, color: Colors.white, size: 48),
                  ),
                  const SizedBox(height: 24),
                  _field('Full Name', _n),
                  _field('Age', _a, t: TextInputType.number),
                  _field('Date of Birth', _d),
                  _field('Phone Number', _ph, t: TextInputType.phone),
                  _field('Address', _addr, lines: 2),
                  _field('Medical Info (optional)', _m, lines: 3),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kRed,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        elevation: 8,
                        shadowColor: kRed.withOpacity(0.5),
                      ),
                      child: _saving
                          ? const CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2)
                          : const Text('Save Profile',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
    );
  }
}

// ═══════════════════════════════════════════
// FAKE POLICE CALL SCREEN
// ═══════════════════════════════════════════
class FakeCallScreen extends StatefulWidget {
  const FakeCallScreen({super.key});
  @override
  State<FakeCallScreen> createState() => _FakeCallScreenState();
}

class _FakeCallScreenState extends State<FakeCallScreen>
    with SingleTickerProviderStateMixin {
  final _player = AudioPlayer();
  late AnimationController _ring;
  late Animation<double> _ringAnim;
  bool _answered = false;
  int _secs = 0;

  @override
  void initState() {
    super.initState();
    _ring = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _ringAnim = Tween(begin: 0.88, end: 1.0)
        .animate(CurvedAnimation(parent: _ring, curve: Curves.easeInOut));
    HapticFeedback.vibrate();
  }

  void _startTimer() {
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted || !_answered) return false;
      setState(() => _secs++);
      return true;
    });
  }

  Future<void> _answer() async {
    setState(() {
      _answered = true;
      _secs = 0;
    });
    _ring.stop();
    _startTimer();
    HapticFeedback.mediumImpact();
    try {
      await _player.setAsset('assets/audio/police_call.mp3');
      await _player.play();
    } catch (e) {
      debugPrint('Audio: $e');
    }
  }

  Future<void> _decline() async {
    await _player.stop();
    if (mounted) Navigator.pop(context);
  }

  String get _time =>
      '${(_secs ~/ 60).toString().padLeft(2, '0')}:${(_secs % 60).toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _ring.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050510),
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0A1428), Color(0xFF050510), Color(0xFF000208)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 30),
                child: Column(children: [
                  Text(
                    _answered ? 'Active Call' : 'Incoming Call...',
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.6),
                        fontSize: 15,
                        letterSpacing: 1),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _answered ? _time : 'Police Control Room',
                    style: TextStyle(
                      color: _answered ? Colors.greenAccent : Colors.white38,
                      fontSize: 15,
                      letterSpacing: 2,
                    ),
                  ),
                ]),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ScaleTransition(
                      scale: _answered
                          ? const AlwaysStoppedAnimation(1.0)
                          : _ringAnim,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (!_answered) ...[
                            Container(
                              width: 180,
                              height: 180,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: Colors.blue.withOpacity(0.12),
                                    width: 1),
                              ),
                            ),
                            Container(
                              width: 155,
                              height: 155,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: Colors.blue.withOpacity(0.2),
                                    width: 1.5),
                              ),
                            ),
                          ],
                          Container(
                            width: 124,
                            height: 124,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: _answered
                                    ? [
                                        Colors.green.shade600,
                                        Colors.green.shade900
                                      ]
                                    : [
                                        const Color(0xFF0D47A1),
                                        const Color(0xFF1A237E)
                                      ],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      (_answered ? Colors.green : Colors.blue)
                                          .withOpacity(0.45),
                                  blurRadius: 35,
                                  spreadRadius: 6,
                                )
                              ],
                            ),
                            child: const Icon(Icons.local_police_rounded,
                                size: 58, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),
                    const Text('Police',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 36,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1,
                        )),
                    const SizedBox(height: 8),
                    Text(
                      _answered ? 'Connected' : 'Tamil Nadu Police • Incoming',
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.4), fontSize: 13),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 56),
                child: _answered
                    ? _btn(Icons.call_end_rounded, const Color(0xFFDC143C),
                        'End Call', _decline)
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _btn(Icons.call_end_rounded, const Color(0xFFDC143C),
                              'Decline', _decline),
                          _btn(Icons.call_rounded, const Color(0xFF2ECC71),
                              'Answer', _answer),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _btn(IconData icon, Color color, String label, VoidCallback onTap) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: [
                BoxShadow(
                    color: color.withOpacity(0.55),
                    blurRadius: 22,
                    spreadRadius: 4)
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 34),
          ),
        ),
        const SizedBox(height: 10),
        Text(label,
            style: TextStyle(
                color: Colors.white.withOpacity(0.65),
                fontSize: 13,
                fontWeight: FontWeight.w500)),
      ],
    );
  }
}
