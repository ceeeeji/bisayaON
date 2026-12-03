import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class OtpCodeField extends StatefulWidget {
  const OtpCodeField({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onSubmitted,
    this.textInputAction = TextInputAction.done,
  });

  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onSubmitted;
  final TextInputAction textInputAction;

  @override
  State<OtpCodeField> createState() => _OtpCodeFieldState();
}

class _OtpCodeFieldState extends State<OtpCodeField> {
  final _focus = FocusNode();
  int _tappedDigit = 0;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final accent = Theme.of(context).colorScheme.primary;
    final code = widget.controller;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 304),
      child: LayoutBuilder(
        builder: (context, space) {
          const gap = 6.0;
          final width = (space.maxWidth - gap * 5) / 6;
          return SizedBox(
            height: 54,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ListenableBuilder(
                  listenable: Listenable.merge([code, _focus]),
                  builder: (_, _) {
                    final text = code.text;
                    final cursor = code.selection.start.clamp(0, 5);
                    return ExcludeSemantics(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(6, (i) {
                          final active =
                              enabled && _focus.hasFocus && i == cursor;
                          return Container(
                            width: width,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: active
                                    ? accent
                                    : Theme.of(context).colorScheme.outline,
                                width: active ? 2 : 1,
                              ),
                              color: active
                                  ? Theme.of(context).colorScheme.primary
                                        .withValues(alpha: .06)
                                  : Theme.of(context).scaffoldBackgroundColor,
                            ),
                            child: Text(
                              i < text.length ? text[i] : '',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          );
                        }),
                      ),
                    );
                  },
                ),
                // One native editable control retains paste, autofill and screen-reader support.
                Listener(
                  onPointerDown: (event) {
                    _tappedDigit = (event.localPosition.dx / (width + gap))
                        .floor()
                        .clamp(0, 5)
                        .toInt();
                  },
                  child: Semantics(
                    label: 'Six-digit code',
                    child: TextField(
                      controller: code,
                      focusNode: _focus,
                      autofocus: true,
                      readOnly: !enabled,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      keyboardType: TextInputType.number,
                      autocorrect: false,
                      enableSuggestions: false,
                      showCursor: false,
                      style: const TextStyle(color: Colors.transparent),
                      decoration: const InputDecoration(
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        const _SixDigits(),
                      ],
                      onTap: () {
                        final i = _tappedDigit
                            .clamp(0, code.text.length)
                            .toInt();
                        code.selection = TextSelection(
                          baseOffset: i,
                          extentOffset: i < code.text.length ? i + 1 : i,
                        );
                      },
                      textInputAction: widget.textInputAction,
                      onSubmitted: (_) {
                        if (enabled) widget.onSubmitted();
                      },
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// A complete pasted/autofilled code replaces any digits already in the field.
class _SixDigits extends TextInputFormatter {
  const _SixDigits();
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length <= 6) return newValue;
    final end = newValue.selection.extentOffset;
    final inserted =
        newValue.text.length -
        oldValue.text.length +
        (oldValue.selection.isValid
            ? oldValue.selection.end - oldValue.selection.start
            : 0);
    if (inserted >= 6 && end >= inserted && end <= newValue.text.length) {
      return TextEditingValue(
        text: newValue.text.substring(end - inserted, end - inserted + 6),
        selection: const TextSelection.collapsed(offset: 6),
      );
    }
    return oldValue;
  }
}
