import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import 'chat_controller.dart';

const uploadExtensions = [
  'pdf', 'docx', 'txt', 'md', 'csv', 'xlsx', 'json', 'png', 'jpg', 'jpeg', 'webp', //
  'js', 'ts', 'jsx', 'tsx', 'py', 'java', 'cpp', 'c', 'html', 'css', 'sql', 'yaml', 'yml', 'xml', 'zip', 'dart', 'go', 'rs', 'kt', 'swift',
];

String fileSize(int b) => b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : b >= 1024 ? '${(b / 1024).round()} KB' : '$b B';

({IconData icon, Color color, String label}) fileStyle(String name, [String kind = '']) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'pdf' => (icon: Icons.picture_as_pdf_rounded, color: const Color(0xFFEF4444), label: 'PDF'),
    'docx' || 'doc' => (icon: Icons.description_rounded, color: const Color(0xFF3B82F6), label: 'DOC'),
    'csv' || 'xlsx' || 'xls' => (icon: Icons.table_chart_rounded, color: NxColors.emerald, label: ext.toUpperCase()),
    'json' => (icon: Icons.data_object_rounded, color: const Color(0xFFF59E0B), label: 'JSON'),
    'png' || 'jpg' || 'jpeg' || 'webp' => (icon: Icons.image_rounded, color: NxColors.purple, label: 'IMG'),
    'zip' => (icon: Icons.folder_zip_rounded, color: const Color(0xFF8B5CF6), label: 'ZIP'),
    'txt' || 'md' => (icon: Icons.article_rounded, color: const Color(0xFF64748B), label: ext.toUpperCase()),
    _ => (icon: Icons.code_rounded, color: NxColors.indigo, label: ext.isEmpty ? 'FILE' : ext.toUpperCase()),
  };
}

/// A file being attached in the composer.
class PendingFile {
  PendingFile({required this.name, required this.bytes}) : localId = '${DateTime.now().microsecondsSinceEpoch}-$name';
  final String localId, name;
  final List<int> bytes;
  String status = 'uploading';
  double progress = 0;
  String? id, error, kind;
  http.Client? client;
  int get size => bytes.length;
  bool get isImage => RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false).hasMatch(name);
  MsgFile? get asMsgFile => id == null ? null : MsgFile(id: id!, name: name, kind: kind ?? (isImage ? 'image' : 'document'), size: size, bytes: isImage ? bytes : null);
}

Future<void> uploadPending(ApiClient api, PendingFile f, VoidCallback changed) async {
  f
    ..status = 'uploading'
    ..progress = 0
    ..error = null
    ..client = http.Client();
  changed();
  try {
    final res = await api.uploadWithProgress('/v1/attachments', fileName: f.name, bytes: f.bytes, client: f.client!, onProgress: (p) {
      f.progress = p;
      if (p >= 1) f.status = 'processing';
      changed();
    }) as Map;
    final a = Map<String, dynamic>.from(res['attachment'] as Map);
    f
      ..id = a['id'] as String
      ..kind = a['kind'] as String?
      ..status = 'ready';
  } on ApiException catch (e) {
    f
      ..status = e.status == -1 ? 'cancelled' : 'failed'
      ..error = e.message;
  } catch (e) {
    f
      ..status = 'failed'
      ..error = errorText(e);
  } finally {
    f.client?.close();
    f.client = null;
    changed();
  }
}

class PendingFileCard extends StatelessWidget {
  const PendingFileCard({super.key, required this.file, required this.onRemove, required this.onRetry});
  final PendingFile file;
  final VoidCallback onRemove, onRetry;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final st = fileStyle(file.name, file.kind ?? '');
    final status = switch (file.status) {
      'uploading' => 'Uploading ${(file.progress * 100).round()}%',
      'processing' => 'Processing…',
      'ready' => 'Ready',
      'cancelled' => 'Cancelled',
      _ => file.error ?? 'Failed',
    };
    final failed = file.status == 'failed' || file.status == 'cancelled';
    return Reveal(
      offset: 8,
      child: Container(
        width: 210,
        margin: const EdgeInsets.only(right: 8),
        child: LiquidGlass(
          radius: 16,
          blur: 12,
          shadow: false,
          padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (file.isImage)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(Uint8List.fromList(file.bytes), width: 44, height: 44, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 132),
                )
              else
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: st.color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                  child: Icon(st.icon, color: st.color, size: 20),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  Text('${fileSize(file.size)} · $status', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: failed ? nx.danger : (file.status == 'ready' ? NxColors.emerald : nx.muted))),
                ]),
              ),
              if (failed) LiquidIconButton(icon: Icons.refresh_rounded, tooltip: 'Retry', size: 30, onPressed: onRetry),
              LiquidIconButton(
                icon: Icons.close_rounded,
                tooltip: file.status == 'uploading' ? 'Cancel upload' : 'Remove',
                size: 30,
                onPressed: () {
                  if (file.status == 'uploading') file.client?.close();
                  onRemove();
                },
              ),
            ]),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              child: file.status == 'uploading' || file.status == 'processing'
                  ? Padding(
                      padding: const EdgeInsets.only(top: 6, right: 6),
                      child: file.status == 'processing'
                          ? const LinearProgressIndicator(minHeight: 3)
                          : AnimatedBar(value: file.progress, height: 3, color: NxColors.indigo),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ]),
        ),
      ),
    );
  }
}

/// File chip on a sent message; tap to preview.
class MessageFileChip extends ConsumerWidget {
  const MessageFileChip({super.key, required this.file, this.onDark = false});
  final MsgFile file;
  final bool onDark;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = fileStyle(file.name, file.kind);
    if (file.isImage) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6, left: 6),
        child: GestureDetector(
          onTap: () => showAttachmentPreview(context, ref.read(apiProvider), file),
          child: Hero(
            tag: 'img-${file.id}',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(width: 190, height: 190, child: AttachmentImage(file: file)),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 6),
      child: DepthButton(
        onPressed: () => showAttachmentPreview(context, ref.read(apiProvider), file),
        variant: DepthVariant.glass,
        height: 44,
        radius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(st.icon, color: st.color, size: 20),
          const SizedBox(width: 8),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
          const SizedBox(width: 6),
          Text(fileSize(file.size), style: TextStyle(fontSize: 11.5, color: context.nx.muted, fontWeight: FontWeight.w400)),
        ]),
      ),
    );
  }
}

Future<void> showAttachmentPreview(BuildContext context, ApiClient api, MsgFile file) => showLiquidDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 640),
          child: FutureBuilder(
            future: api.get('/v1/attachments/${file.id}'),
            builder: (ctx, snap) {
              final st = fileStyle(file.name, file.kind);
              Widget body;
              if (snap.connectionState != ConnectionState.done) {
                body = const Padding(padding: EdgeInsets.all(24), child: ShimmerBars(lines: 6));
              } else if (snap.hasError) {
                body = Padding(padding: const EdgeInsets.all(24), child: Text(errorText(snap.error!)));
              } else {
                final p = Map<String, dynamic>.from((snap.data as Map)['preview'] as Map);
                final a = Map<String, dynamic>.from((snap.data as Map)['attachment'] as Map);
                final meta = Map<String, dynamic>.from((a['meta'] as Map?) ?? const {});
                if (p['image'] is String) {
                  final data = (p['image'] as String).split(',').last;
                  body = InteractiveViewer(child: Image.memory(base64Decode(data), fit: BoxFit.contain));
                } else if (p['table'] is List && (p['table'] as List).isNotEmpty) {
                  final rows = (p['table'] as List).map((r) => (r as List).map((c) => c.toString()).toList()).toList();
                  final cols = rows.first.length;
                  body = SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: [for (var i = 0; i < cols; i++) DataColumn(label: Text(rows.first[i], style: const TextStyle(fontWeight: FontWeight.w700)))],
                        rows: [for (final r in rows.skip(1)) DataRow(cells: [for (var i = 0; i < cols; i++) DataCell(Text(i < r.length ? r[i] : ''))])],
                      ),
                    ),
                  );
                } else {
                  body = SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText((p['text'] as String?) ?? 'No preview available.', style: TextStyle(fontFamily: file.kind == 'code' ? 'monospace' : null, fontSize: 13.5, height: 1.5)),
                  );
                }
                body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      [fileSize(file.size), if (meta['pages'] != null) '${meta['pages']} pages', if (meta['rows'] != null) '${meta['rows']} rows', if (meta['sheets'] is List) '${(meta['sheets'] as List).length} sheets'].join(' · '),
                      style: TextStyle(color: context.nx.muted, fontSize: 12.5),
                    ),
                  ),
                  Expanded(child: body),
                ]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
                  child: Row(children: [
                    Icon(st.icon, color: st.color),
                    const SizedBox(width: 10),
                    Expanded(child: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                    LiquidIconButton(icon: Icons.close_rounded, tooltip: 'Close', onPressed: () => Navigator.pop(ctx)),
                  ]),
                ),
                Expanded(child: body),
              ]);
            },
          ),
        ),
      ),
    );


/// Image of an attachment: local bytes when just sent, otherwise loaded once from the server.
class AttachmentImage extends ConsumerWidget {
  const AttachmentImage({required this.file});
  final MsgFile file;
  static final _cache = <String, Future<Uint8List?>>{};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nx = context.nx;
    if (file.bytes != null) return Image.memory(Uint8List.fromList(file.bytes!), fit: BoxFit.cover, cacheWidth: 570, gaplessPlayback: true);
    final future = _cache.putIfAbsent(file.id, () async {
      final data = await ref.read(apiProvider).get('/v1/attachments/${file.id}') as Map;
      final uri = (data['preview'] as Map?)?['image'] as String?;
      final i = uri?.indexOf('base64,') ?? -1;
      return i < 0 ? null : base64Decode(uri!.substring(i + 7));
    });
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snap) {
        final b = snap.data;
        if (b != null) return Image.memory(b, fit: BoxFit.cover, cacheWidth: 570, gaplessPlayback: true);
        return Container(
          color: nx.raised,
          alignment: Alignment.center,
          child: snap.hasError || snap.connectionState == ConnectionState.done
              ? Icon(Icons.image_not_supported_outlined, color: nx.muted)
              : const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
        );
      },
    );
  }
}
