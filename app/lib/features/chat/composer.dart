import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../../widgets/rabbit_badge.dart';
import '../local/offline_voice.dart';
import 'attachments.dart';
import 'chat_controller.dart';

/// Floating Liquid Glass composer: attachments row, input, and a tools row.
class Composer extends ConsumerStatefulWidget {
  const Composer({
    super.key,
    required this.draftKey,
    required this.target,
    required this.streaming,
    required this.onSend,
    required this.onStop,
    required this.onPickTarget,
    this.onListeningChanged,
    this.onImage,
    this.incognito = false,
  });

  /// Set when the chat can draw pictures offline: the composer then shows an "Image" toggle,
  /// and while it's on, sending calls this with the prompt instead of [onSend].
  final ValueChanged<String>? onImage;

  final String draftKey;
  final ChatTarget? target;
  final bool streaming;
  final bool incognito;
  final void Function(String text, List<MsgFile> files, bool? webSearch) onSend;
  final VoidCallback onStop;
  final VoidCallback onPickTarget;
  final ValueChanged<bool>? onListeningChanged;

  @override
  ConsumerState<Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<Composer> {
  late final TextEditingController _text = TextEditingController(text: chatDrafts[widget.draftKey] ?? '');
  final _focus = FocusNode();
  final _speech = SpeechToText();
  final List<PendingFile> _files = [];
  bool _listening = false;
  bool _focused = false;
  int _hop = 0;
  late bool _hasText = _text.text.trim().isNotEmpty;
  late bool _isEmpty = _text.text.isEmpty;
  bool? _web;
  String _beforeSpeech = '';

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      chatDrafts[widget.draftKey] = _text.text;
      // Only the hint and the send button depend on the text, and only on whether it is
      // empty: rebuild on that change, not on every keystroke.
      final has = _text.text.trim().isNotEmpty;
      final empty = _text.text.isEmpty;
      if (has != _hasText || empty != _isEmpty) {
        setState(() {
          _hasText = has;
          _isEmpty = empty;
        });
      }
    });
    _focus.addListener(() => setState(() => _focused = _focus.hasFocus));
  }

  @override
  void dispose() {
    for (final f in _files) {
      f.client?.close();
    }
    _text.dispose();
    _focus.dispose();
    _speech.stop();
    if (_offlineMic) OfflineVoice.instance.cancelListening();
    super.dispose();
  }

  bool get _uploading => _files.any((f) => f.status == 'uploading' || f.status == 'processing');
  bool get _canSend => !widget.streaming && !_uploading && _hasText;

  void _send() {
    if (widget.target == null) {
      widget.onPickTarget();
      return;
    }
    if (_uploading) {
      showSnack(context, 'Wait for uploads to finish.');
      return;
    }
    if (!_canSend) return;
    if (_imageMode && widget.onImage != null) {
      widget.onImage!(_text.text);
      _text.clear();
      chatDrafts.remove(widget.draftKey);
      return;
    }
    final ready = _files.where((f) => f.status == 'ready').map((f) => f.asMsgFile!).toList();
    widget.onSend(_text.text, ready, _web);
    _text.clear();
    chatDrafts.remove(widget.draftKey);
    setState(() => _files.removeWhere((f) => f.status == 'ready'));
  }

  Future<void> _attach() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: uploadExtensions, withData: true, allowMultiple: true);
    if (result == null || !mounted) return;
    final api = ref.read(apiProvider);
    for (final f in result.files.take(10 - _files.length)) {
      if (f.bytes == null) continue;
      if (f.size > 10 * 1024 * 1024) {
        showSnack(context, '${f.name} is over 10 MB.');
        continue;
      }
      final p = PendingFile(name: f.name, bytes: f.bytes!);
      setState(() => _files.add(p));
      uploadPending(api, p, () {
        if (mounted) setState(() {});
      });
    }
  }

  /// On-device chats use the bundled Whisper model, so voice input works with no internet.
  bool get _useWhisper => widget.target?.isLocal == true && OfflineVoice.instance.supported;
  bool _offlineMic = false;
  bool _transcribing = false;
  bool _imageMode = false;

  Future<void> _toggleWhisper() async {
    final voice = OfflineVoice.instance;
    if (_listening) {
      _setListening(false);
      setState(() => _transcribing = true);
      try {
        final said = await voice.stopAndTranscribe();
        if (!mounted) return;
        if (said.isEmpty) {
          showSnack(context, 'Didn’t catch that. Hold the phone closer and try again.');
        } else {
          _text.text = '$_beforeSpeech$said';
          _text.selection = TextSelection.collapsed(offset: _text.text.length);
        }
      } on VoiceException catch (e) {
        if (mounted) showSnack(context, e.message);
      } finally {
        _offlineMic = false;
        if (mounted) setState(() => _transcribing = false);
      }
      return;
    }
    try {
      await voice.startListening(onLimit: () {
        if (_listening && _offlineMic) _toggleWhisper(); // Whisper's 30 s limit
      });
      _offlineMic = true;
      _beforeSpeech = _text.text.isEmpty ? '' : '${_text.text.trimRight()} ';
      _setListening(true);
    } on VoiceException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  Future<void> _toggleVoice() async {
    if (_transcribing) return;
    if (_offlineMic || (!_listening && _useWhisper)) return _toggleWhisper();
    if (_listening) {
      await _speech.stop();
      _setListening(false);
      return;
    }
    final ok = await _speech.initialize(
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') _setListening(false);
      },
      onError: (_) => _setListening(false),
    );
    if (!mounted) return;
    if (!ok) {
      showSnack(context, 'Voice input isn’t available. Check microphone permission.');
      return;
    }
    _beforeSpeech = _text.text.isEmpty ? '' : '${_text.text.trimRight()} ';
    _setListening(true);
    await _speech.listen(onResult: (r) {
      _text.text = '$_beforeSpeech${r.recognizedWords}';
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
    });
  }

  void _setListening(bool v) {
    if (!mounted || _listening == v) return;
    setState(() => _listening = v);
    widget.onListeningChanged?.call(v);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final desktopLike = kIsWeb || const [TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux].contains(defaultTargetPlatform);
    if (desktopLike && e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final target = widget.target;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: _focused ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.18), blurRadius: 24, spreadRadius: 1)] : const [],
      ),
      child: GlowBorder(
        active: _focused || widget.streaming,
        radius: 28,
        child: LiquidGlass(
        radius: 28,
        interactive: true,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            child: _files.isEmpty
                ? const SizedBox(width: double.infinity)
                : SizedBox(
                    height: 64,
                    child: ListView(scrollDirection: Axis.horizontal, children: [
                      for (final f in _files)
                        PendingFileCard(
                          key: ValueKey(f.localId),
                          file: f,
                          onRemove: () {
                            setState(() => _files.remove(f));
                            if (f.id != null) ref.read(apiProvider).delete('/v1/attachments/${f.id}').ignore();
                          },
                          onRetry: () => uploadPending(ref.read(apiProvider), f, () {
                            if (mounted) setState(() {});
                          }),
                        ),
                    ]),
                  ),
          ),
          Focus(
            onKeyEvent: _onKey,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              minLines: 1,
              maxLines: 7,
              textInputAction: TextInputAction.newline,
              keyboardType: TextInputType.multiline,
              style: TextStyle(fontSize: 16, color: nx.ink),
              decoration: InputDecoration(
                hint: _isEmpty
                    ? RotatingHint(
                        hints: widget.incognito
                            ? const ['Incognito: not saved, nothing learned', 'Ask anything privately']
                            : const [
                                'Ask Rabbit AI anything…',
                                'Attach a PDF, sheet, image or code',
                                'Say “try again, but shorter” to regenerate',
                                'Say “share this chat” for a public link',
                                'Ask it to write an email for you',
                              ],
                        style: TextStyle(color: nx.faint, fontSize: 16),
                      )
                    : null,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              ),
            ),
          ),
          Row(children: [
            LiquidIconButton(
              icon: Icons.add_rounded,
              tooltip: 'Attach files',
              onPressed: widget.streaming || _files.length >= 10
                  ? null
                  : (target?.isLocal ?? false)
                      // Files are read on the server; the on-device model works with text only.
                      ? () => showSnack(context, 'Attachments need a cloud model and a connection. Paste the text instead, or switch models.')
                      : _attach,
            ),
            // Expanded (not Flexible + Spacer) so the model name can use all the free space.
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: LiquidPressable(
                onTap: () {
                  setState(() => _hop++);
                  widget.onPickTarget();
                },
                radius: 14,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    RabbitBadge(size: 22, busy: widget.streaming, hopKey: _hop),
                    const SizedBox(width: 9),
                    Flexible(
                      child: Text(target?.label ?? 'Choose agent or model', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: nx.ink)),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: nx.ink),
                  ]),
                ),
              ),
              ),
            ),
            if (!(target?.isLocal ?? false))
            LiquidIconButton(
              icon: switch (_web) { null => Icons.travel_explore_rounded, true => Icons.public_rounded, false => Icons.public_off_rounded },
              tooltip: switch (_web) { null => 'Web search: automatic', true => 'Web search: on', false => 'Web search: off' },
              active: _web == true,
              onPressed: () => setState(() => _web = switch (_web) { null => true, true => false, false => null }),
            ),
            if (widget.onImage != null)
              LiquidIconButton(
                icon: _imageMode ? Icons.brush_rounded : Icons.image_outlined,
                tooltip: _imageMode ? 'Image mode on: your message is drawn offline' : 'Create an image (offline)',
                active: _imageMode,
                onPressed: () => setState(() => _imageMode = !_imageMode),
              ),
            LiquidIconButton(
              icon: _transcribing ? Icons.hourglass_top_rounded : (_listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded),
              tooltip: _transcribing
                  ? 'Transcribing on your phone…'
                  : _listening
                      ? (_offlineMic ? 'Stop and transcribe (offline)' : 'Stop voice input')
                      : (_useWhisper ? 'Voice input (offline Whisper)' : 'Voice input'),
              active: _listening,
              onPressed: widget.streaming ? null : _toggleVoice,
            ),
            const SizedBox(width: 4),
            SendOrb(streaming: widget.streaming, enabled: _canSend, onSend: _send, onStop: widget.onStop),
          ]),
        ]),
      ),
      ),
    );
  }
}

/// Kept for older call sites.
class Attachment {
  const Attachment(this.name, this.text);
  final String name;
  final String text;
}
