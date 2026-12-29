import 'package:material_ui/material_ui.dart';

const narratorBackground = Color(0xff0d1513);
const narratorSurface = Color(0xff15211e);
const narratorBorder = Color(0xff2e423b);
const narratorMint = Color(0xffb7e0cb);
const narratorInk = Color(0xffeef3ea);
const narratorMuted = Color(0xffa7bbb0);

ThemeData narratorTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: narratorMint,
    brightness: Brightness.dark,
  ).copyWith(
    primary: narratorMint,
    onPrimary: narratorBackground,
    secondaryContainer: const Color(0xff29473c),
    onSecondaryContainer: narratorInk,
    surface: narratorSurface,
    onSurface: narratorInk,
    onSurfaceVariant: narratorMuted,
    outline: narratorBorder,
    outlineVariant: narratorBorder,
  );

  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: narratorBackground,
    dividerColor: narratorBorder,
    appBarTheme: const AppBarTheme(
      backgroundColor: narratorBackground,
      scrolledUnderElevation: 0,
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: narratorSurface,
      indicatorColor: Color(0xff29473c),
      elevation: 0,
      height: 72,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: narratorBackground,
      contentPadding: const EdgeInsets.all(16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: narratorBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: narratorBorder),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}

class NarratorPanel extends StatelessWidget {
  const NarratorPanel({
    required this.child,
    this.padding = const EdgeInsets.all(20),
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: narratorSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: narratorBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class NarratorHero extends StatelessWidget {
  const NarratorHero({
    required this.title,
    required this.icon,
    required this.child,
    super.key,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 23, 22, 21),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: narratorBorder),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff284238), Color(0xff14231f)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontFamily: 'serif',
                    fontSize: 41,
                    height: 1.08,
                    letterSpacing: -1.6,
                    color: narratorInk,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xff33554a),
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Icon(icon, size: 23, color: narratorMint),
                ),
              ),
            ],
          ),
          const SizedBox(height: 17),
          child,
        ],
      ),
    );
  }
}
