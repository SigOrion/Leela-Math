import 'package:flutter/material.dart';

import 'collect/collect_screen.dart';
import 'try/try_screen.dart';

void main() => runApp(const LeelaMathApp());

class LeelaMathApp extends StatelessWidget {
  const LeelaMathApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Leela Math',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void go(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
    return Scaffold(
      appBar: AppBar(title: const Text('Leela Math (পরীক্ষামূলক)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.edit_note),
              title: const Text('শব্দ + অঙ্ক পরীক্ষা'),
              subtitle: const Text('এক লাইনে বাংলা শব্দ আর অঙ্ক লিখে দেখুন কী চেনে'),
              onTap: () => go(const TryScreen()),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.draw),
              title: const Text('নমুনা সংগ্রহ'),
              subtitle: const Text('একটা একটা চিহ্ন লিখে ট্রেনিংয়ের নমুনা দিন'),
              onTap: () => go(const CollectScreen()),
            ),
          ),
        ],
      ),
    );
  }
}
