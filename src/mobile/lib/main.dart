import 'package:flutter/material.dart';
import 'screens/nong_tro_ai_home.dart';

void main() {
  runApp(const NongTroAIApp());
}

class NongTroAIApp extends StatelessWidget {
  const NongTroAIApp({super.key});

  @override
  Widget build(BuildContext context) {
    const forestGreen = Color(0xFF2E7D32);
    const amberWarning = Color(0xFFF57C00);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Nông Trợ AI - Giám sát Canh tác & Tra cứu Vật tư',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: forestGreen,
          primary: forestGreen,
          secondary: amberWarning,
          surface: const Color(0xFFF7F9F7),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: forestGreen,
          foregroundColor: Colors.white,
          elevation: 1,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(44, 44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(44, 44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
      home: const NongTroAIHome(),
    );
  }
}