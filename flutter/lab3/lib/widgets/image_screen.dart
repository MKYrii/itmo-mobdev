import 'package:flutter/material.dart';

class ImageScreen extends StatelessWidget {
  final String url;

  const ImageScreen({super.key, required this.url});

  @override
  Widget build(BuildContext c) =>
      Scaffold(
        appBar: AppBar(),
        body: Center(
          child: InteractiveViewer(
            child: Image.network(
              url,
              errorBuilder: (_, e, s) =>
              const Text('Не удалось загрузить изображение'),
              loadingBuilder: (_, ch, p) =>
              p == null ? ch : const CircularProgressIndicator(),
            ),
          ),
        ),
      );
}
