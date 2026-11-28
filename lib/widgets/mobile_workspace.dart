import 'package:flutter/material.dart';

/// The page scaffold owns keyboard resizing. Keeping the inset here lets the
/// editor decide which controls to hide without applying keyboard space twice.
class MobileWorkspace extends StatelessWidget {
  final Widget body;
  final Widget bottomNavigationBar;

  const MobileWorkspace({
    super.key,
    required this.body,
    required this.bottomNavigationBar,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    body: body,
    bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
        ? null
        : bottomNavigationBar,
  );
}
