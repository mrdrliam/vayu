part of '../main.dart';

typedef L = LucideIcons;
const bg = Color(0xff0b1020),
    card = Color(0xff151d32),
    edge = Color(0xff29334c),
    pale = Color(0xffabb9d3),
    ink = Color(0xfff3f6ff),
    peach = Color(0xffffb395),
    mint = Color(0xff76ebca),
    blue = Color(0xffa7bcff);
const gap = SizedBox(width: 10, height: 10);
const largeGap = SizedBox(width: 20, height: 20);

TextStyle style(
  double n, [
  Color c = ink,
  FontWeight weight = FontWeight.w500,
]) => TextStyle(
  fontFamily: 'Manrope',
  fontFamilyFallback: const ['Vazir'],
  fontSize: n,
  color: c,
  fontWeight: weight,
  height: 1.45,
);

Widget txt(
  String s, [
  double n = 14,
  Color c = ink,
  FontWeight w = FontWeight.w500,
]) => Text(
  s,
  style: style(n, c, w),
  overflow: TextOverflow.ellipsis,
  maxLines: 1,
);
BoxDecoration box([Color c = card, double r = 18, Color line = edge]) =>
    BoxDecoration(
      color: c,
      borderRadius: BorderRadius.circular(r),
      border: Border.all(color: line),
    );
Widget actionIcon(
  IconData icon,
  String hint,
  VoidCallback? onTap, {
  Color color = pale,
  bool filled = false,
}) => IconButton(
  tooltip: hint,
  onPressed: onTap,
  style: IconButton.styleFrom(
    backgroundColor: filled ? Colors.white.withValues(alpha: .065) : null,
    minimumSize: const Size(44, 44),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  ),
  icon: Icon(icon, size: 20, color: onTap == null ? edge : color),
);
Widget primary(
  String text,
  IconData icon,
  VoidCallback? tap, {
  bool soft = false,
}) => FilledButton.icon(
  onPressed: tap,
  icon: Icon(icon, size: 19),
  label: FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1)),
  style: FilledButton.styleFrom(
    minimumSize: const Size(48, 48),
    padding: const EdgeInsets.symmetric(horizontal: 11),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    textStyle: style(14, ink, FontWeight.w700),
    backgroundColor: soft ? edge : peach,
    foregroundColor: soft ? ink : bg,
  ),
);
Widget mark() => Directionality(
  textDirection: TextDirection.ltr,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset('assets/logo.png', width: 37),
      const SizedBox(width: 5),
      const Text(
        'Vayu',
        style: TextStyle(
          fontFamily: 'Manrope',
          fontSize: 26,
          letterSpacing: -1.1,
          fontWeight: FontWeight.w800,
          color: ink,
        ),
      ),
    ],
  ),
);
