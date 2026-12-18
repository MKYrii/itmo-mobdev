import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../services/api_service.dart';

class ImageScreen extends StatefulWidget {
  final ApiService api;
  final String image;
  const ImageScreen({super.key, required this.api, required this.image});
  @override
  State<ImageScreen> createState() => _ImageScreenState();
}
class _ImageScreenState extends State<ImageScreen> {
  Uint8List? bytes; bool loading = true; String? error;
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final cached = await widget.api.cache.readImage('full_${widget.image}');
    if (cached != null && mounted) setState(() { bytes = cached; loading = false; error = null; });
    try {
      final response = await widget.api.image(widget.image);
      await widget.api.cache.saveImage('full_${widget.image}', response.bodyBytes);
      if (mounted) setState(() { bytes = response.bodyBytes; loading = false; error = null; });
    } catch (_) {
      if (mounted && bytes == null) setState(() { loading = false; error = 'Для загрузки полноразмерного изображения нужен интернет'; });
    }
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: Center(child: bytes != null
      ? InteractiveViewer(child: Image.memory(bytes!))
      : loading ? const CircularProgressIndicator()
      : Column(mainAxisSize: MainAxisSize.min, children: [Text(error ?? 'Не удалось загрузить изображение'), TextButton(onPressed: () { setState(() { loading = true; error = null; }); _load(); }, child: const Text('Повторить'))])),
  );
}
