import 'package:flutter/material.dart';

class ImageScreen extends StatefulWidget {
  final String url;

  const ImageScreen({super.key, required this.url});

  @override
  State<ImageScreen> createState() => _ImageScreenState();
}

class _ImageScreenState extends State<ImageScreen> {
  int retry = 0;

  @override
  Widget build(BuildContext c) =>
      Scaffold(
        appBar: AppBar(),
        body: Center(
          child: InteractiveViewer(
            child: Image.network(
              '${widget.url}?retry=$retry',
              errorBuilder: (_, e, s) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Не удалось загрузить изображение'),
                  TextButton(
                    onPressed: () => setState(() => retry++),
                    child: const Text('Повторить'),
                  ),
                ],
              ),
              loadingBuilder: (_, ch, p) =>
              p == null ? ch : const CircularProgressIndicator(),
            ),
          ),
        ),
      );
}
