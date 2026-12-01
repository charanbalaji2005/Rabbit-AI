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
    this.incognito = false,
  });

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
  bool _speechReady = false;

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
    super.dispose();
  }

  bool get _uploading => _files.any((f) => f.status == 'uploading' || f.status == 'processing');
  bool get _hasReadyFiles => _files.any((f) => f.status == 'ready');
  bool get _canSend => !widget.streaming && !_uploading && (_hasText || _hasReadyFiles);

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
    final failed = _files.where((f) => f.status == 'failed' || f.status == 'cancelled').toList();
    if (failed.isNotEmpty) {
      showSnack(context, '“${failed.first.name}” didn’t upload: ${failed.first.error ?? 'try again'}. Retry or remove it first.');
      return;
    }
    final ready = _files.where((f) => f.status == 'ready').map((f) => f.asMsgFile!).toList();
    final text = _text.text.trim().isEmpty && ready.isNotEmpty
        ? (ready.every((f) => f.isImage) ? 'What’s in this image?' : 'Look at the attached file.')
        : _text.text;
    widget.onSend(text, ready, _web);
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

  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      _setListening(false);
      return;
    }
    // Initialise once: it asks for the microphone permission the first time.
    if (!_speechReady) {
      _speechReady = await _speech.initialize(
        onStatus: (s) {
          if (s == 'done' || s == 'notListening') _setListening(false);
        },
        onError: (e) {
          _setListening(false);
          if (mounted) showSnack(context, _speechError(e.errorMsg));
        },
      );
    }
    if (!mounted) return;
    if (!_speechReady) {
      final permanent = await _speech.hasPermission == false;
      if (!mounted) return;
      showSnack(
        context,
        permanent
            ? 'Allow microphone access for Rabbit AI in your phone’s Settings → Apps → Rabbit AI → Permissions.'
            : 'Voice input isn’t available on this device. Install or enable the Google app (speech services) and try again.',
      );
      return;
    }
    _beforeSpeech = _text.text.isEmpty ? '' : '${_text.text.trimRight()} ';
    HapticFeedback.mediumImpact();
    _setListening(true);
    await _speech.listen(
      onResult: (r) {
        _text.text = '$_beforeSpeech${r.recognizedWords}';
        _text.selection = TextSelection.collapsed(offset: _text.text.length);
      },
      // Long enough for a full question; stops after a 4 s pause. Live words appear as you speak.
      listenOptions: SpeechListenOptions(
        listenFor: const Duration(minutes: 1),
        pauseFor: const Duration(seconds: 4),
        partialResults: true,
        listenMode: ListenMode.dictation,
        cancelOnError: true,
        autoPunctuation: true,
      ),
    );
  }

  String _speechError(String code) => switch (code) {
        'error_permission' || 'error_insufficient_permissions' => 'Microphone permission is off. Allow it in Settings → Apps → Rabbit AI → Permissions.',
        'error_no_match' || 'error_speech_timeout' => 'Didn’t catch that. Tap the mic and speak a little closer.',
        'error_network' || 'error_network_timeout' || 'error_server' => 'Voice needs an internet connection for speech recognition. Check your connection.',
        'error_busy' || 'error_recognizer_busy' => 'The speech service is busy. Try again in a moment.',
        'error_audio' || 'error_audio_error' => 'The microphone is being used by another app.',
        _ => 'Voice input stopped ($code). Try again.',
      };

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
            LiquidIconButton(icon: Icons.add_rounded, tooltip: 'Attach files', onPressed: widget.streaming || _files.length >= 10 ? null : _attach),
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
            LiquidIconButton(
              icon: switch (_web) { null => Icons.travel_explore_rounded, true => Icons.public_rounded, false => Icons.public_off_rounded },
              tooltip: switch (_web) { null => 'Web search: automatic', true => 'Web search: on', false => 'Web search: off' },
              active: _web == true,
              onPressed: () => setState(() => _web = switch (_web) { null => true, true => false, false => null }),
            ),
            LiquidIconButton(
              icon: _listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded,
              tooltip: _listening ? 'Stop voice input' : 'Voice input',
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
