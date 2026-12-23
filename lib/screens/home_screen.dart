import 'package:flutter/material.dart';
import '../config/app_config.dart';
import 'webview_screen.dart';

class HomeScreen extends StatelessWidget {
  final AppConfig config;
  const HomeScreen({super.key, required this.config});

  void _openSite(BuildContext context, SiteConfig site) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebViewScreen(config: config, site: site),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sites = config.sites;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Pilih Aplikasi',
              style: TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 24),
            for (var i = 0; i < sites.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: ElevatedButton(
                  autofocus: i == 0,
                  onPressed: () => _openSite(context, sites[i]),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(280, 64),
                    backgroundColor: const Color(0xFF1E1E1E),
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    '${i + 1}. ${sites[i].name}',
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
