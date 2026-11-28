import 'package:flutter/material.dart';

class AppColors {
  static const background = Color(0xFFF1F6FC),
      panel = Color(0xFFE8F0FC),
      editorSurface = Colors.white;
  static const accent = Color(0xFF3267C8),
      accentSoft = Color(0xFFBBD4FF),
      ink = Color(0xFF253549),
      dateInk = Color(0xFF245EAE);
  static const memoHighlight = Color(0xFFFFF6D6),
      memoHighlightBorder = Color(0xFFE7D594);
  static const textDark = Color(0xFF253549),
      textGray = Color(0xFF596D83),
      textOnPrimary = Colors.white,
      divider = Color(0xFFD5E1F0);
  static const mint = Color(0xFFDFF2FF), paperEdge = Color(0xFFCCD9EC);
  static BoxDecoration paper({bool mint = false}) => BoxDecoration(
    color: mint ? const Color(0xFFF3FAFF) : editorSurface,
    borderRadius: BorderRadius.circular(22),
    border: Border.all(color: Colors.white, width: 2),
    boxShadow: const [
      BoxShadow(color: paperEdge, offset: Offset(0, 5)),
      BoxShadow(
        color: Color(0x15334C77),
        offset: Offset(0, 10),
        blurRadius: 20,
      ),
    ],
  );
}
