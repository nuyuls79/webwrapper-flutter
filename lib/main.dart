import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'config/app_config.dart';
import 'config/config_parser.dart';
import 'screens/home_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final AppConfig config = await ConfigParser.loadConfig();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  runApp(WebWrapApp(config: config));
}

class WebWrapApp extends StatelessWidget {
  final AppConfig config;

  const WebWrapApp({
    super.key,
    required this.config,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: config.app.name,
      debugShowCheckedModeBanner: false,
      themeMode: config.theme.mode,
      theme: ThemeData(
        primaryColor: config.theme.light.primaryColor,
        colorScheme: ColorScheme.fromSeed(
          seedColor: config.theme.light.primaryColor,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        primaryColor: config.theme.dark.primaryColor,
        colorScheme: ColorScheme.fromSeed(
          seedColor: config.theme.dark.primaryColor,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: HomeScreen(config: config),
    );
  }
}
