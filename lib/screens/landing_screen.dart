import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/reader_surface.dart';
import '../widgets/workspace_ui.dart';

class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key, this.onLogin, this.onRegister});
  final VoidCallback? onLogin, onRegister;
  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  final _scroll = ScrollController();
  final _heroKey = GlobalKey();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _explore() {
    if (!_scroll.hasClients) return;
    final box = _heroKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final target = math.min(box.size.height, _scroll.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 550),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  bottom: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: narrow ? 16 : 40,
                vertical: 16,
              ),
              child: Row(
                children: [
                  BrandMark(compact: narrow),
                  const Spacer(),
                  if (!narrow)
                    TextButton(
                      onPressed: _explore,
                      child: const Text('Explore the tools'),
                    ),
                  TextButton(
                    onPressed: widget.onLogin,
                    child: const Text('Log in'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: widget.onRegister,
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: narrow ? 14 : 24,
                      ),
                    ),
                    child: const Text('Register'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, viewport) => CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: ReaderSurface(
                        key: _heroKey,
                        radius: 0,
                        color: const Color(0xFF083E37),
                        child: Container(
                          constraints: BoxConstraints(
                            minHeight: math.max(560, viewport.maxHeight),
                          ),
                          alignment: Alignment.center,
                          padding: EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: narrow ? 54 : 76,
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1100),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: const Color(0xFF427565),
                                    ),
                                    borderRadius: BorderRadius.circular(30),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Cebuano',
                                        style: TextStyle(
                                          color: Color(0xFFC6EEDB),
                                          fontSize: 13,
                                          letterSpacing: .6,
                                        ),
                                      ),
                                      Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        child: Icon(
                                          Icons.swap_horiz,
                                          color: Color(0xFFC6EEDB),
                                          size: 16,
                                        ),
                                      ),
                                      Text(
                                        'English',
                                        style: TextStyle(
                                          color: Color(0xFFC6EEDB),
                                          fontSize: 13,
                                          letterSpacing: .6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 32),
                                Semantics(
                                  header: true,
                                  child: Text.rich(
                                    const TextSpan(
                                      children: [
                                        TextSpan(
                                          text: 'Read the signs.\n',
                                          style: TextStyle(
                                            color: Color(0xFFF5FAF6),
                                          ),
                                        ),
                                        TextSpan(
                                          text: 'Find the words.',
                                          style: TextStyle(
                                            color: Color(0xFFABEDC8),
                                          ),
                                        ),
                                      ],
                                    ),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: narrow ? 48 : 94,
                                      fontWeight: FontWeight.w700,
                                      height: 1.08,
                                      letterSpacing: narrow ? -2 : -5,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 26),
                                const ConstrainedDescription(),
                                const SizedBox(height: 32),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 12,
                                  runSpacing: 12,
                                  children: [
                                    FilledButton.icon(
                                      onPressed: widget.onRegister,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xFFBEF3D3,
                                        ),
                                        foregroundColor: const Color(
                                          0xFF143E31,
                                        ),
                                      ),
                                      label: const Text('Create an account'),
                                      icon: const Icon(
                                        Icons.arrow_forward,
                                        size: 18,
                                      ),
                                      iconAlignment: IconAlignment.end,
                                    ),
                                    OutlinedButton(
                                      onPressed: _explore,
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.white,
                                        side: const BorderSide(
                                          color: Color(0xFF5D8A79),
                                        ),
                                      ),
                                      child: const Text('Explore the tools'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 50),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 26,
                                  runSpacing: 14,
                                  children: [
                                    for (final item in [
                                      (Icons.document_scanner_outlined, 'Scan'),
                                      (Icons.translate, 'Translate'),
                                      (Icons.volume_up_outlined, 'Listen'),
                                    ])
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            item.$1,
                                            color: const Color(0xFF9ACDB6),
                                            size: 18,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            item.$2,
                                            style: const TextStyle(
                                              color: Color(0xFFD9EBE2),
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    for (var i = 0; i < 3; i++)
                      SliverLayoutBuilder(
                        builder: (context, geometry) {
                          final lift = MediaQuery.disableAnimationsOf(context)
                              ? 0.0
                              : 24 *
                                    (1 -
                                        (geometry.remainingPaintExtent / 280)
                                            .clamp(0.0, 1.0));
                          return SliverToBoxAdapter(
                            child: _FeatureSection(index: i, lift: lift),
                          );
                        },
                      ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 56,
                        ),
                        child: Column(
                          children: [
                            Text(
                              'Make the words your own.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 20),
                            FilledButton(
                              onPressed: widget.onRegister,
                              child: const Text('Get started with bisayaON'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: narrow ? 24 : 40,
                          vertical: 28,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                        ),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 24,
                          runSpacing: 16,
                          children: [
                            const BrandMark(compact: true),
                            Text(
                              'Signage and Document Reader with Bisaya Text-to-Speech',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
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

class ConstrainedDescription extends StatelessWidget {
  const ConstrainedDescription({super.key});
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 510),
    child: const Text(
      'A little clarity for everyday life. Read printed text, translate between Cebuano and English, and listen in Cebuano.',
      textAlign: TextAlign.center,
      style: TextStyle(color: Color(0xFFD1E6DC), fontSize: 18, height: 1.65),
    ),
  );
}

class _FeatureSection extends StatelessWidget {
  const _FeatureSection({required this.index, required this.lift});
  final int index;
  final double lift;
  @override
  Widget build(BuildContext context) {
    final titles = [
      'A photo. A starting point.',
      'Across languages.\nCloser to meaning.',
      'Words you can hear.',
    ];
    final labels = ['Image scanning', 'Translation', 'Cebuano speech'];
    final descriptions = [
      'Upload a sign or a printed document. Review the extracted text, make corrections, and keep your scans together in Document History.',
      'Move between Cebuano and English with your own text or the words from a scan. Save a translation when you want to return to it.',
      'Turn Cebuano text into speech when you’re ready to listen. Play, pause, or replay the audio at your own pace.',
    ];
    final icons = [
      Icons.document_scanner_outlined,
      Icons.translate,
      Icons.graphic_eq,
    ];
    return LayoutBuilder(
      builder: (context, space) {
        final wide = space.maxWidth >= 850;
        final copy = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  icons[index],
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Text(
                  labels[index],
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Text(
              titles[index],
              style: TextStyle(
                fontSize: wide ? 44 : 32,
                height: 1.15,
                letterSpacing: -1.7,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              descriptions[index],
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        );
        final preview = Transform.translate(
          offset: Offset(0, lift),
          child: _FeaturePreview(index),
        );
        return Container(
          color: index == 1 ? const Color(0xFFEAF1ED) : null,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 64 : 24,
            vertical: wide ? 86 : 50,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1160),
            child: wide
                ? Row(
                    children: [
                      Expanded(child: index == 1 ? preview : copy),
                      const SizedBox(width: 80),
                      Expanded(child: index == 1 ? copy : preview),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [copy, const SizedBox(height: 32), preview],
                  ),
          ),
        );
      },
    );
  }
}

class _FeaturePreview extends StatelessWidget {
  const _FeaturePreview(this.index);
  final int index;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: const Color(0xFFDCEBE2),
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: const Color(0xFFD0E2D7)),
    ),
    child: Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0E163D2D),
            blurRadius: 28,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                [
                  Icons.photo_outlined,
                  Icons.translate,
                  Icons.volume_up_outlined,
                ][index],
                size: 18,
                color: const Color(0xFF087F73),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    'Reading a shop sign',
                    'Cebuano to English',
                    'Ready to listen',
                  ][index],
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Text(
                'Example',
                style: TextStyle(fontSize: 11, color: Color(0xFF60716C)),
              ),
            ],
          ),
          const SizedBox(height: 26),
          if (index == 0)
            Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 30),
              decoration: BoxDecoration(
                color: const Color(0xFFF6E5A8),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'ABLI',
                style: TextStyle(
                  fontSize: 48,
                  color: Color(0xFF234638),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8,
                ),
              ),
            )
          else ...[
            Text(
              index == 1 ? 'Cebuano' : 'Cebuano text',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              index == 1 ? 'Abli' : 'Maayong adlaw.',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 16),
          Text(
            ['Extracted text', 'English', 'Cebuano speech'][index],
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          if (index < 2)
            Text(
              index == 0 ? 'ABLI' : 'Open',
              style: Theme.of(context).textTheme.titleLarge,
            )
          else
            SizedBox(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < 25; i++)
                    Container(
                      width: 4,
                      height: 8 + 30 * math.sin(i * 1.7).abs(),
                      decoration: BoxDecoration(
                        color: const Color(0xFF69B89A),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
