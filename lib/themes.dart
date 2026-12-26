import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PocketThemeStyle extends ThemeExtension<PocketThemeStyle> {
  final LinearGradient heroGradient;
  final Color glowColor;
  final Color cardBorderColor;
  final double cardRadius;
  final String themeTitle;

  const PocketThemeStyle({
    required this.heroGradient,
    required this.glowColor,
    required this.cardBorderColor,
    required this.cardRadius,
    required this.themeTitle,
  });

  @override
  PocketThemeStyle copyWith({
    LinearGradient? heroGradient,
    Color? glowColor,
    Color? cardBorderColor,
    double? cardRadius,
    String? themeTitle,
  }) {
    return PocketThemeStyle(
      heroGradient: heroGradient ?? this.heroGradient,
      glowColor: glowColor ?? this.glowColor,
      cardBorderColor: cardBorderColor ?? this.cardBorderColor,
      cardRadius: cardRadius ?? this.cardRadius,
      themeTitle: themeTitle ?? this.themeTitle,
    );
  }

  @override
  PocketThemeStyle lerp(ThemeExtension<PocketThemeStyle>? other, double t) {
    if (other is! PocketThemeStyle) return this;
    return PocketThemeStyle(
      heroGradient:
          LinearGradient.lerp(heroGradient, other.heroGradient, t) ??
              heroGradient,
      glowColor: Color.lerp(glowColor, other.glowColor, t) ?? glowColor,
      cardBorderColor:
          Color.lerp(cardBorderColor, other.cardBorderColor, t) ??
              cardBorderColor,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t) ?? cardRadius,
      themeTitle: t < 0.5 ? themeTitle : other.themeTitle,
    );
  }
}

class ThemePreset {
  final String id;
  final String name;
  final String subtitle;
  final Color primary;
  final Color accent;
  final Color scaffoldBg;
  final Color cardBg;
  final Color borderColor;
  final double radius;
  final Brightness brightness;
  final IconData icon;

  const ThemePreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.primary,
    required this.accent,
    required this.scaffoldBg,
    required this.cardBg,
    required this.borderColor,
    required this.radius,
    required this.brightness,
    required this.icon,
  });
}

const List<ThemePreset> kThemePresets = [
  ThemePreset(
    id: 'emerald',
    name: 'Emerald',
    subtitle: 'Clean Dark Fintech',
    primary: Color(0xFF00BFA5),
    accent: Color(0xFF00796B),
    scaffoldBg: Color(0xFF0B1014),
    cardBg: Color(0xFF141C22),
    borderColor: Color(0xFF22303A),
    radius: 16,
    brightness: Brightness.dark,
    icon: Icons.account_balance_wallet,
  ),
  ThemePreset(
    id: 'spiderman',
    name: 'Spider-Man',
    subtitle: 'Crimson & Suit Blue',
    primary: Color(0xFFDA5047),
    accent: Color(0xFF0648A9),
    scaffoldBg: Color(0xFF070914),
    cardBg: Color(0xFF111526),
    borderColor: Color(0xFF2C3559),
    radius: 16,
    brightness: Brightness.dark,
    icon: Icons.bug_report,
  ),
  ThemePreset(
    id: 'batman',
    name: 'Batman',
    subtitle: 'Gotham Pitch & Gold',
    primary: Color(0xFFF5C518),
    accent: Color(0xFF3A4150),
    scaffoldBg: Color(0xFF07080A),
    cardBg: Color(0xFF13151B),
    borderColor: Color(0xFF2B303C),
    radius: 10,
    brightness: Brightness.dark,
    icon: Icons.nightlight_round,
  ),
  ThemePreset(
    id: 'valorant',
    name: 'Valorant',
    subtitle: 'Tactical Red & Teal',
    primary: Color(0xFFFA4454),
    accent: Color(0xFF17E6C3),
    scaffoldBg: Color(0xFF0A0F14),
    cardBg: Color(0xFF141E28),
    borderColor: Color(0xFF2D3844),
    radius: 4,
    brightness: Brightness.dark,
    icon: Icons.gps_fixed,
  ),
  ThemePreset(
    id: 'doomsday',
    name: 'Doomsday',
    subtitle: 'Cloak Green & Silver',
    primary: Color(0xFF08BF7C),
    accent: Color(0xFF1D761C),
    scaffoldBg: Color(0xFF050606),
    cardBg: Color(0xFF121C14),
    borderColor: Color(0xFF2D4231),
    radius: 8,
    brightness: Brightness.dark,
    icon: Icons.shield,
  ),
  ThemePreset(
    id: 'cyberpunk',
    name: 'Cyberpunk',
    subtitle: 'Neon Cyan & Magenta',
    primary: Color(0xFF00E5FF),
    accent: Color(0xFFFF2A85),
    scaffoldBg: Color(0xFF070812),
    cardBg: Color(0xFF121426),
    borderColor: Color(0xFF2B2F55),
    radius: 12,
    brightness: Brightness.dark,
    icon: Icons.bolt,
  ),
  ThemePreset(
    id: 'daylight',
    name: 'Daylight',
    subtitle: 'Crisp Minimal Light',
    primary: Color(0xFF00897B),
    accent: Color(0xFF0F766E),
    scaffoldBg: Color(0xFFF5F7FA),
    cardBg: Color(0xFFFFFFFF),
    borderColor: Color(0xFFDCE3EC),
    radius: 16,
    brightness: Brightness.light,
    icon: Icons.wb_sunny_outlined,
  ),
];

const List<Color> kCustomSwatches = [
  Color(0xFF00BFA5), // Teal
  Color(0xFFFA4454), // Valorant Red
  Color(0xFFF5C518), // Bat Gold
  Color(0xFF08BF7C), // Doom Green
  Color(0xFF3B82F6), // Electric Blue
  Color(0xFF8B5CF6), // Violet
  Color(0xFFEC4899), // Cyber Pink
  Color(0xFFFF7043), // Coral Orange
  Color(0xFF06B6D4), // Cyan
  Color(0xFFA3E635), // Acid Lime
  Color(0xFFB07D37), // Bronze
  Color(0xFFDBD8CC), // Metallic Silver
];

class ThemeController extends ChangeNotifier {
  String presetId = 'emerald';
  Color customPrimary = const Color(0xFF8B5CF6);
  Color customAccent = const Color(0xFF06B6D4);
  String customSurface = 'amoled'; // 'amoled', 'slate', 'light'
  double customRadius = 14;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    presetId = prefs.getString('theme_preset_id') ?? 'emerald';
    customPrimary =
        Color(prefs.getInt('theme_custom_primary') ?? 0xFF8B5CF6);
    customAccent = Color(prefs.getInt('theme_custom_accent') ?? 0xFF06B6D4);
    customSurface = prefs.getString('theme_custom_surface') ?? 'amoled';
    customRadius = prefs.getDouble('theme_custom_radius') ?? 14;
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme_preset_id', presetId);
    await prefs.setInt('theme_custom_primary', customPrimary.toARGB32());
    await prefs.setInt('theme_custom_accent', customAccent.toARGB32());
    await prefs.setString('theme_custom_surface', customSurface);
    await prefs.setDouble('theme_custom_radius', customRadius);
  }

  Future<void> selectPreset(String id) async {
    HapticFeedback.selectionClick();
    presetId = id;
    notifyListeners();
    await _persist();
  }

  Future<void> updateCustom({
    Color? primary,
    Color? accent,
    String? surface,
    double? radius,
  }) async {
    HapticFeedback.selectionClick();
    presetId = 'custom';
    if (primary != null) customPrimary = primary;
    if (accent != null) customAccent = accent;
    if (surface != null) customSurface = surface;
    if (radius != null) customRadius = radius;
    notifyListeners();
    await _persist();
  }

  ThemeData buildThemeData() {
    if (presetId == 'custom') {
      final isLight = customSurface == 'light';
      final isAmoled = customSurface == 'amoled';
      final bg = isLight
          ? const Color(0xFFF4F6F9)
          : (isAmoled ? const Color(0xFF050507) : const Color(0xFF10141C));
      final card = isLight
          ? Colors.white
          : (isAmoled ? const Color(0xFF121218) : const Color(0xFF1A2230));
      final border = isLight
          ? const Color(0xFFDCE2EC)
          : customPrimary.withAlpha(70);

      return _assembleTheme(
        title: 'Custom Studio',
        primary: customPrimary,
        accent: customAccent,
        scaffoldBg: bg,
        cardBg: card,
        borderColor: border,
        radius: customRadius,
        brightness: isLight ? Brightness.light : Brightness.dark,
      );
    }

    final preset = kThemePresets.firstWhere(
      (p) => p.id == presetId,
      orElse: () => kThemePresets.first,
    );

    return _assembleTheme(
      title: preset.name,
      primary: preset.primary,
      accent: preset.accent,
      scaffoldBg: preset.scaffoldBg,
      cardBg: preset.cardBg,
      borderColor: preset.borderColor,
      radius: preset.radius,
      brightness: preset.brightness,
    );
  }

  ThemeData _assembleTheme({
    required String title,
    required Color primary,
    required Color accent,
    required Color scaffoldBg,
    required Color cardBg,
    required Color borderColor,
    required double radius,
    required Brightness brightness,
  }) {
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      primary: primary,
      secondary: accent,
      brightness: brightness,
      surface: cardBg,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: borderColor, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardBg,
        indicatorColor: primary.withAlpha(48),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor:
            primary.computeLuminance() > 0.55 ? Colors.black : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      extensions: [
        PocketThemeStyle(
          heroGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [primary, accent],
          ),
          glowColor: primary.withAlpha(75),
          cardBorderColor: borderColor,
          cardRadius: radius,
          themeTitle: title,
        ),
      ],
    );
  }
}

class ThemeStudioSheet extends StatelessWidget {
  final ThemeController controller;

  const ThemeStudioSheet({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final onSurfaceMuted = onSurface.withAlpha(155);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isCustom = controller.presetId == 'custom';
        final onCustomHero = controller.customPrimary.computeLuminance() > 0.62
            ? Colors.black87
            : Colors.white;

        return SafeArea(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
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
                  'Theme Studio',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'Pick a character/game preset or build your own below.',
                  style: TextStyle(fontSize: 13, color: onSurfaceMuted),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final tileWidth = (constraints.maxWidth - 10) / 2;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        ...kThemePresets.map((p) {
                          final selected = controller.presetId == p.id;
                          return _PresetTile(
                            width: tileWidth,
                            name: p.name,
                            subtitle: p.subtitle,
                            primary: p.primary,
                            accent: p.accent,
                            icon: p.icon,
                            selected: selected,
                            onTap: () => controller.selectPreset(p.id),
                          );
                        }),
                        _PresetTile(
                          width: tileWidth,
                          name: 'Custom',
                          subtitle: 'Build Your Own',
                          primary: controller.customPrimary,
                          accent: controller.customAccent,
                          icon: Icons.palette,
                          selected: isCustom,
                          onTap: () => controller.selectPreset('custom'),
                        ),
                      ],
                    );
                  },
                ),
                if (isCustom) ...[
                  const Divider(height: 28),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          controller.customPrimary,
                          controller.customAccent,
                        ],
                      ),
                      borderRadius:
                          BorderRadius.circular(controller.customRadius),
                      boxShadow: [
                        BoxShadow(
                          color: controller.customPrimary.withAlpha(75),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'LIVE PREVIEW',
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.0,
                                fontWeight: FontWeight.w700,
                                color: onCustomHero.withAlpha(195),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '₹1,420.00',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: onCustomHero,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withAlpha(55),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            'Safe: ₹185/day',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: onCustomHero,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Primary Color',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  _SwatchRow(
                    selected: controller.customPrimary,
                    onPick: (c) => controller.updateCustom(primary: c),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Gradient Accent Color',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  _SwatchRow(
                    selected: controller.customAccent,
                    onPick: (c) => controller.updateCustom(accent: c),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Background Surface',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('AMOLED Black'),
                        selected: controller.customSurface == 'amoled',
                        onSelected: (_) =>
                            controller.updateCustom(surface: 'amoled'),
                      ),
                      ChoiceChip(
                        label: const Text('Deep Slate'),
                        selected: controller.customSurface == 'slate',
                        onSelected: (_) =>
                            controller.updateCustom(surface: 'slate'),
                      ),
                      ChoiceChip(
                        label: const Text('Clean Light'),
                        selected: controller.customSurface == 'light',
                        onSelected: (_) =>
                            controller.updateCustom(surface: 'light'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Card Corner Style',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Tactical Sharp'),
                        selected: controller.customRadius <= 6,
                        onSelected: (_) => controller.updateCustom(radius: 4),
                      ),
                      ChoiceChip(
                        label: const Text('Sleek'),
                        selected: controller.customRadius > 6 &&
                            controller.customRadius < 18,
                        onSelected: (_) => controller.updateCustom(radius: 14),
                      ),
                      ChoiceChip(
                        label: const Text('Rounded Pill'),
                        selected: controller.customRadius >= 18,
                        onSelected: (_) => controller.updateCustom(radius: 22),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PresetTile extends StatelessWidget {
  final double width;
  final String name;
  final String subtitle;
  final Color primary;
  final Color accent;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _PresetTile({
    required this.width,
    required this.name,
    required this.subtitle,
    required this.primary,
    required this.accent,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: width,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            colors: [
              primary.withAlpha(selected ? 64 : 40),
              accent.withAlpha(selected ? 46 : 26),
            ],
          ),
          border: Border.all(
            color: selected ? primary : onSurface.withAlpha(32),
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, color: primary, size: 20),
                Row(
                  children: [
                    CircleAvatar(radius: 6, backgroundColor: primary),
                    const SizedBox(width: 4),
                    CircleAvatar(radius: 6, backgroundColor: accent),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle, size: 15, color: primary),
              ],
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: onSurface.withAlpha(155)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwatchRow extends StatelessWidget {
  final Color selected;
  final ValueChanged<Color> onPick;

  const _SwatchRow({required this.selected, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: kCustomSwatches.map((color) {
        final isSelected = selected.toARGB32() == color.toARGB32();
        return GestureDetector(
          onTap: () => onPick(color),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: isSelected ? onSurface : Colors.transparent,
                width: 2.5,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: color.withAlpha(120),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
            child: isSelected
                ? Icon(
                    Icons.check,
                    size: 18,
                    color: color.computeLuminance() > 0.55
                        ? Colors.black
                        : Colors.white,
                  )
                : null,
          ),
        );
      }).toList(),
    );
  }
}
