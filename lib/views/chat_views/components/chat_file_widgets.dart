import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_file_service.dart';

/// The colour and icon of a kind of document.
({Color color, IconData icon}) documentKind(String extension) =>
    switch (extension) {
      'pdf' => (color: const Color(0xFFFF453A), icon: Icons.picture_as_pdf),
      'doc' || 'docx' || 'odt' || 'rtf' => (
        color: const Color(0xFF0A84FF),
        icon: Icons.description_rounded,
      ),
      'xls' || 'xlsx' || 'ods' || 'csv' => (
        color: const Color(0xFF30D158),
        icon: Icons.table_chart_rounded,
      ),
      'ppt' ||
      'pptx' ||
      'odp' => (color: const Color(0xFFFF9F0A), icon: Icons.slideshow_rounded),
      'zip' => (color: const Color(0xFFBF5AF2), icon: Icons.folder_zip),
      _ => (color: const Color(0xFF8E8E93), icon: Icons.article_rounded),
    };

/// A document's badge: its kind's colour and icon, with its ending below.
class DocumentBadge extends StatelessWidget {
  final String extension;
  final double size;
  const DocumentBadge({super.key, required this.extension, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final kind = documentKind(extension);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [kind.color, Color.lerp(kind.color, Colors.black, 0.25)!],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(kind.icon, color: Colors.white, size: size * 0.46),
          if (extension.isNotEmpty && size >= 40)
            Text(
              extension.toUpperCase(),
              maxLines: 1,
              style: TextStyle(
                color: Colors.white,
                fontSize: size * 0.2,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
            ),
        ],
      ),
    );
  }
}

/// A document in a bubble: its badge, name and size, and whether it's on
/// the phone. Tap to download (once) and open it.
class DocumentMessageBody extends StatefulWidget {
  final String messageId;
  final ChatFile file;
  final bool mine;
  final Color foreground;

  /// The time and tick, bottom right.
  final Widget meta;

  const DocumentMessageBody({
    super.key,
    required this.messageId,
    required this.file,
    required this.mine,
    required this.foreground,
    required this.meta,
  });

  @override
  State<DocumentMessageBody> createState() => _DocumentMessageBodyState();
}

class _DocumentMessageBodyState extends State<DocumentMessageBody> {
  bool _onPhone = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(DocumentMessageBody old) {
    super.didUpdateWidget(old);
    if (old.messageId != widget.messageId) _check();
  }

  Future<void> _check() async {
    final f = await ChatFileStore.existing(widget.messageId, widget.file.name);
    if (mounted && _onPhone != (f != null)) {
      setState(() => _onPhone = f != null);
    }
  }

  Future<void> _open() async {
    final error = await ChatFileOpener.instance.open(
      widget.messageId,
      widget.file,
    );
    if (error != null) AppToast.error(error);
    _check();
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.foreground;
    final file = widget.file;
    final ext = file.extension;
    final width = MediaQuery.sizeOf(context).width * 0.66;
    return ValueListenableBuilder<Map<String, double>>(
      valueListenable: ChatFileOpener.instance.progress,
      builder: (context, downloads, _) {
        final progress = downloads[widget.messageId];
        Widget action;
        if (progress != null) {
          action = GestureDetector(
            onTap: () => ChatFileOpener.instance.cancel(widget.messageId),
            child: SizedBox(
              width: 30,
              height: 30,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox.expand(
                    child: CircularProgressIndicator(
                      value: progress > 0.02 ? progress : null,
                      strokeWidth: 2.5,
                      color: fg,
                      backgroundColor: fg.withValues(alpha: 0.2),
                    ),
                  ),
                  Icon(Icons.close_rounded, size: 16, color: fg),
                ],
              ),
            ),
          );
        } else if (!_onPhone) {
          action = Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: fg.withValues(alpha: 0.5)),
            ),
            child: Icon(Icons.arrow_downward_rounded, size: 17, color: fg),
          );
        } else {
          action = const SizedBox.shrink();
        }
        return SizedBox(
          width: width.clamp(220.0, 280.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: fg.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: progress == null ? _open : null,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        DocumentBadge(extension: ext),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                file.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: fg,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  height: 1.25,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  if (ext.isNotEmpty) ext.toUpperCase(),
                                  fileSizeLabel(file.size),
                                ].join(' · '),
                                style: TextStyle(
                                  color: fg.withValues(alpha: 0.65),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        action,
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Align(alignment: Alignment.centerRight, child: widget.meta),
            ],
          ),
        );
      },
    );
  }
}

/// My document while it uploads: its badge, name and progress (tap the
/// cross to stop), or "tap to retry" if the upload failed.
class PendingFileBubble extends StatelessWidget {
  final PendingFile file;
  final Color bubbleColor;
  final Gradient? bubbleGradient;
  final Color textColor;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  const PendingFileBubble({
    super.key,
    required this.file,
    required this.bubbleColor,
    required this.textColor,
    required this.onRetry,
    required this.onDiscard,
    this.bubbleGradient,
  });

  @override
  Widget build(BuildContext context) {
    final pick = file.pick;
    final failed = file.failed;
    final dot = pick.name.lastIndexOf('.');
    final ext = dot < 0 ? '' : pick.name.substring(dot + 1).toLowerCase();
    final fg = textColor;
    const radius = BorderRadius.only(
      topLeft: Radius.circular(20),
      topRight: Radius.circular(20),
      bottomLeft: Radius.circular(20),
      bottomRight: Radius.circular(6),
    );
    final width = MediaQuery.sizeOf(context).width * 0.66;
    return Align(
      alignment: Alignment.centerRight,
      child: GestureDetector(
        onTap: failed ? onRetry : null,
        child: Container(
          width: width.clamp(220.0, 280.0) + 12,
          margin: const EdgeInsets.only(top: 6, bottom: 2),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: bubbleGradient == null ? bubbleColor : null,
            gradient: bubbleGradient,
            borderRadius: radius,
          ),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                DocumentBadge(extension: ext),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pick.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        failed
                            ? 'Not sent · tap to retry'
                            : '${fileSizeLabel(pick.size)} · '
                                  '${(file.progress * 100).round()}%',
                        style: TextStyle(
                          color: failed
                              ? const Color(0xFFFF453A)
                              : fg.withValues(alpha: 0.7),
                          fontSize: 12,
                          fontWeight: failed
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (failed)
                  IconButton(
                    tooltip: 'Discard',
                    onPressed: onDiscard,
                    icon: Icon(Icons.close_rounded, color: fg),
                  )
                else
                  GestureDetector(
                    onTap: onDiscard,
                    child: SizedBox(
                      width: 30,
                      height: 30,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: file.progress > 0.02
                                  ? file.progress
                                  : null,
                              strokeWidth: 2.5,
                              color: fg,
                              backgroundColor: fg.withValues(alpha: 0.2),
                            ),
                          ),
                          Icon(Icons.close_rounded, size: 16, color: fg),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks before sending the picked documents. True to send.
Future<bool?> confirmSendDocuments(
  BuildContext context, {
  required List<DocumentPick> picks,
  required String toName,
}) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        picks.length == 1
            ? 'Send to $toName?'
            : 'Send ${picks.length} documents to $toName?',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final p in picks)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      DocumentBadge(extension: _extOf(p.name), size: 36),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              fileSizeLabel(p.size),
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Send'),
        ),
      ],
    ),
  );
}

String _extOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}
