import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/reader_surface.dart';

const _tools = [
  (
    name: 'Image scanning',
    title: 'Start with a sign.',
    detail:
        'Choose a photo of a sign or a printed page. In this example, the reader picks out the word on a shopfront sign.',
    icon: Icons.document_scanner_outlined,
    tint: Color(0xFFE0EFE5),
    ink: Color(0xFF205747),
  ),
  (
    name: 'Translation',
    title: 'Find its meaning.',
    detail:
        'Work between Cebuano and English. Enter your own text, or explore how a word from a sign translates.',
    icon: Icons.translate,
    tint: Color(0xFFE4EDF5),
    ink: Color(0xFF284F71),
  ),
  (
    name: 'Text-to-speech',
    title: 'Hear the words.',
    detail:
        'Choose the language for a passage you want to hear. This preview shows “Abli” prepared for reading aloud in Cebuano.',
    icon: Icons.graphic_eq,
    tint: Color(0xFFEFE7F1),
    ink: Color(0xFF624464),
  ),
];

class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key, this.onLogin, this.onRegister});

  final VoidCallback? onLogin;
  final VoidCallback? onRegister;

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _explore() {
    if (!_scroll.hasClients) return;
    final hero = _heroKey.currentContext?.findRenderObject();
    if (hero is! RenderBox || !hero.hasSize) return;
    final offset = math.min(hero.size.height, _scroll.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(offset);
    } else {
      _scroll.animateTo(
        offset,
        duration: const Duration(milliseconds: 550),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  final _heroKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _PageWidth(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    const _Wordmark(),
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        if (MediaQuery.sizeOf(context).width >= 720)
                          TextButton(
                            onPressed: _explore,
                            child: const Text('Explore the tools'),
                          ),
                        TextButton(
                          onPressed: widget.onLogin,
                          child: const Text('Log in'),
                        ),
                        FilledButton(
                          onPressed: widget.onRegister,
                          child: const Text('Register'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, viewport) => CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        key: _heroKey,
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _PageWidth(
                          child: ReaderSurface(
                            child: Container(
                              constraints: BoxConstraints(
                                minHeight: math.max(
                                  0.0,
                                  viewport.maxHeight - 12,
                                ),
                              ),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 48,
                              ),
                              child: _Hero(
                                onRegister: widget.onRegister,
                                onExplore: _explore,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    for (var i = 0; i < _tools.length; i++)
                      SliverLayoutBuilder(
                        builder: (context, geometry) {
                          // remainingPaintExtent grows as the chapter enters the viewport.
                          final entrance = (geometry.remainingPaintExtent / 260)
                              .clamp(0.0, 1.0)
                              .toDouble();
                          final lift = MediaQuery.disableAnimationsOf(context)
                              ? 0.0
                              : 24 * (1 - entrance);
                          return SliverToBoxAdapter(
                            child: _PageWidth(
                              child: _Chapter(index: i, previewOffset: lift),
                            ),
                          );
                        },
                      ),
                    const SliverToBoxAdapter(
                      child: _PageWidth(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            'bisayaON   /   Signage and Document Reader with Bisaya Text-to-Speech',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageWidth extends StatelessWidget {
  const _PageWidth({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1500),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width < 720 ? 12 : 36,
        ),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.onRegister, required this.onExplore});
  final VoidCallback? onRegister;
  final VoidCallback onExplore;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      final size = (space.maxWidth * .098).clamp(34.0, 112.0).toDouble();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'CEBUANO  ↔  ENGLISH',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFFC2EACE),
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 26),
          Semantics(
            header: true,
            child: Text.rich(
              const TextSpan(
                children: [
                  TextSpan(text: 'Read the signs.\n'),
                  TextSpan(
                    text: 'Find the words.',
                    style: TextStyle(color: Color(0xFFB7EAC9)),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: size,
                fontWeight: FontWeight.w800,
                height: 1.03,
                letterSpacing: -size * .045,
              ),
            ),
          ),
          const SizedBox(height: 24),
          const _IntroDescription(),
          const SizedBox(height: 32),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: onRegister,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFC7F0C4),
                  foregroundColor: const Color(0xFF123C32),
                ),
                child: const Text('Create an account'),
              ),
              TextButton.icon(
                onPressed: onExplore,
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                icon: const Icon(Icons.arrow_downward, size: 18),
                label: const Text('Explore the tools'),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _IntroDescription extends StatelessWidget {
  const _IntroDescription();
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 480),
    child: const Text(
      'A Cebuano–English workspace for reading everyday signs and documents.',
      textAlign: TextAlign.center,
      style: TextStyle(color: Color(0xFFDFEEE7), fontSize: 18, height: 1.5),
    ),
  );
}

class _Chapter extends StatelessWidget {
  const _Chapter({required this.index, required this.previewOffset});
  final int index;
  final double previewOffset;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      final wide = space.maxWidth >= 820;
      final tool = _tools[index];
      final copy = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Icon(tool.icon, color: tool.ink, size: 20),
              Text(
                tool.name,
                style: TextStyle(color: tool.ink, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              tool.title,
              style: TextStyle(
                fontSize: wide ? 52 : 34,
                letterSpacing: -1.5,
                height: 1.08,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              tool.detail,
              style: const TextStyle(fontSize: 17, height: 1.55),
            ),
          ),
        ],
      );
      final preview = Transform.translate(
        offset: Offset(0, previewOffset),
        child: _Preview(index: index),
      );
      return DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppTheme.border)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            vertical: wide ? 76 : 44,
            horizontal: wide ? 40 : 6,
          ),
          child: wide
              ? Row(
                  children: [
                    Expanded(child: copy),
                    const SizedBox(width: 52),
                    Expanded(child: preview),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [copy, const SizedBox(height: 24), preview],
                ),
        ),
      );
    },
  );
}

class _Preview extends StatelessWidget {
  const _Preview({required this.index});
  final int index;

  @override
  Widget build(BuildContext context) {
    final tool = _tools[index];
    final label = TextStyle(
      color: tool.ink,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );
    final word = AppTheme.documentTextStyle.copyWith(
      fontSize: 28,
      fontWeight: FontWeight.w600,
    );
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: tool.tint,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.web_asset, color: tool.ink, size: 18),
              Text('Workspace preview', style: label),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ['Sample sign', 'Cebuano', 'Text to read aloud'][index],
                  style: label,
                ),
                const SizedBox(height: 12),
                if (index == 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFCDF85),
                      border: Border.all(
                        color: const Color(0xFF514B2E),
                        width: 2,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text('ABLI', style: word.copyWith(letterSpacing: 4)),
                  )
                else
                  Text('Abli', style: word),
                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 16),
                Text(
                  ['Extracted text', 'English', 'Reading language'][index],
                  style: label,
                ),
                Text(
                  ['ABLI', 'Open', 'Cebuano'][index],
                  style: AppTheme.documentTextStyle.copyWith(fontSize: 19),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('Illustrative example', style: label),
        ],
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFF10483E),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(
          Icons.document_scanner_outlined,
          color: Color(0xFFBCEAC8),
          size: 22,
        ),
      ),
      const SizedBox(width: 10),
      const Text(
        'bisayaON',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 23,
          letterSpacing: -.8,
        ),
      ),
    ],
  );
}
