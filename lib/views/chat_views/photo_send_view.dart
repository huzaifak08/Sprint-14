import 'dart:io';
import 'package:flutter/material.dart';

/// A picked photo and its caption.
typedef PhotoToSend = ({String path, String caption});

/// Shows the picked photos before they're sent: swipe through them, add a
/// caption to each, drop any. Returns what to send, or null if cancelled.
Future<List<PhotoToSend>?> showPhotoSendView(
  BuildContext context, {
  required List<String> paths,
  required String toName,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _PhotoSendView(paths: paths, toName: toName),
    ),
  );
}

class _PhotoSendView extends StatefulWidget {
  final List<String> paths;
  final String toName;
  const _PhotoSendView({required this.paths, required this.toName});

  @override
  State<_PhotoSendView> createState() => _PhotoSendViewState();
}

class _PhotoSendViewState extends State<_PhotoSendView> {
  late final List<String> _paths = List.of(widget.paths);
  late final List<String> _captions = List.filled(
    widget.paths.length,
    '',
    growable: true,
  );
  final _pages = PageController();
  final _caption = TextEditingController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    _caption.dispose();
    super.dispose();
  }

  void _show(int i) {
    _captions[_index] = _caption.text;
    setState(() => _index = i);
    _caption.text = _captions[i];
  }

  void _remove() {
    if (_paths.length == 1) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _paths.removeAt(_index);
      _captions.removeAt(_index);
      _index = _index.clamp(0, _paths.length - 1);
      _caption.text = _captions[_index];
    });
    _pages.jumpToPage(_index);
  }

  void _send() {
    _captions[_index] = _caption.text;
    Navigator.pop(context, [
      for (var i = 0; i < _paths.length; i++)
        (path: _paths[i], caption: _captions[i].trim()),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    // Originals can be 12 MP or more: decode them only as big as the screen.
    final screenPx = (media.size.width * media.devicePixelRatio).round();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          widget.toName.isEmpty ? 'Send photos' : 'To ${widget.toName}',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Remove this photo',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: _remove,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: _paths.length,
              onPageChanged: _show,
              itemBuilder: (_, i) => InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: Image.file(
                    File(_paths[i]),
                    fit: BoxFit.contain,
                    cacheWidth: screenPx,
                  ),
                ),
              ),
            ),
          ),
          if (_paths.length > 1)
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                itemCount: _paths.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, i) => GestureDetector(
                  onTap: () => _pages.jumpToPage(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: i == _index ? Colors.white : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(_paths[i]),
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _caption,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 4000,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Add a caption',
                        hintStyle: const TextStyle(color: Colors.white54),
                        counterText: '',
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.12),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FloatingActionButton(
                    heroTag: 'photo_send',
                    onPressed: _send,
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: theme.colorScheme.onPrimary,
                    child: _paths.length > 1
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.send_rounded, size: 20),
                              const SizedBox(width: 2),
                              Text(
                                '${_paths.length}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
