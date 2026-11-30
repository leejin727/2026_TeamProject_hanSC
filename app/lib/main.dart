import 'package:flutter/material.dart';
import 'package:device_preview/device_preview.dart';
import 'package:device_preview/presets.dart';

import 'screens/home_screen.dart';
import 'data/favorite_meetings.dart';
import 'data/favorite_routes.dart';
import 'data/recent_routes.dart';
import 'widgets/language_selector.dart';

void main() async {
  // DevicePreview가 Flutter 초기화도 담당하므로 가장 먼저 호출합니다.
  DevicePreview.enable();

  await LanguageSettings.initialize();
  await FavoriteRoutes.initialize();
  await FavoriteMeetings.initialize();
  await RecentRoutes.initialize();

  await DevicePreview.maybeController?.applyPreset(DevicePresets.pixel9);

  runApp(const SubFitApp());
}

class SubFitApp extends StatelessWidget {
  const SubFitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SubFit',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6557CC)),
        scaffoldBackgroundColor: const Color(0xFFFCFCFF),
      ),
      home: const HomeScreen(),
    );
  }
}
