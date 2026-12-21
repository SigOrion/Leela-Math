import 'package:flutter/material.dart';

import 'collect/collect_screen.dart';

void main() => runApp(const LeelaMathApp());

class LeelaMathApp extends StatelessWidget {
  const LeelaMathApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Leela Math',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const CollectScreen(),
    );
  }
}
