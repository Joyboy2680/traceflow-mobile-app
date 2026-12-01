import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TraceFlowMobileApp());
}

class TraceFlowMobileApp extends StatefulWidget {
  const TraceFlowMobileApp({super.key});

  @override
  State<TraceFlowMobileApp> createState() => _TraceFlowMobileAppState();
}

class _TraceFlowMobileAppState extends State<TraceFlowMobileApp> {
  static const _prefDark = 'tf_dark_mode';
  bool _darkMode = false;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() => _darkMode = prefs.getBool(_prefDark) ?? false);
    }
  }

  Future<void> _toggleTheme() async {
    final next = !_darkMode;
    setState(() => _darkMode = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefDark, next);
  }

  @override
  Widget build(BuildContext context) {
    final lightScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0F2B4C),
      brightness: Brightness.light,
      surface: const Color(0xFFF3F6FA),
    );
    final darkScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2563EB),
      brightness: Brightness.dark,
      surface: const Color(0xFF0B121C),
    );

    return MaterialApp(
      title: 'TraceFlow Mobile',
      debugShowCheckedModeBanner: false,
      themeMode: _darkMode ? ThemeMode.dark : ThemeMode.light,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: lightScheme,
        scaffoldBackgroundColor: const Color(0xFFEEF2F7),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFDCE4EF)),
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: darkScheme,
        scaffoldBackgroundColor: const Color(0xFF0A111A),
        cardTheme: CardThemeData(
          elevation: 0,
          color: const Color(0xFF121C2A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF24354C)),
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF121C2A),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
      ),
      home: HomeScreen(
        darkMode: _darkMode,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}
