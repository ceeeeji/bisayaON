import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/reader_surface.dart';
import '../services/auth_service.dart';
import '../widgets/account_editor.dart';
import '../widgets/image_selection_panel.dart';

enum _Section { scanning, translation, speech, history, settings, account }

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, required this.user, required this.onLogout});

  final AuthUser user;
  final VoidCallback onLogout;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _darkMode = false;

  SwitchThemeData _visibleSwitchTheme(bool dark) {
    return SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return dark ? const Color(0xFF042F2E) : Colors.white;
        }
        return dark ? const Color(0xFFE2E8F0) : const Color(0xFF475569);
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return dark ? const Color(0xFF5EEAD4) : const Color(0xFF0F766E);
        }
        return dark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
      }),
      trackOutlineWidth: const WidgetStatePropertyAll(1.5),
    );
  }

  ThemeData _dashboardTheme() {
    final light = AppTheme.lightTheme;
    if (!_darkMode) {
      return light.copyWith(
        switchTheme: _visibleSwitchTheme(false),
        colorScheme: light.colorScheme.copyWith(
          secondaryContainer: const Color(0xFFCCFBF1),
        ),
      );
    }
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppTheme.primary,
          brightness: Brightness.dark,
        ).copyWith(
          primary: const Color(0xFF5EEAD4),
          onPrimary: const Color(0xFF042F2E),
          surface: const Color(0xFF182434),
          onSurface: const Color(0xFFF1F5F9),
          onSurfaceVariant: const Color(0xFFCBD5E1),
          outline: const Color(0xFF405167),
          secondaryContainer: const Color(0xFF134E4A),
        );
    OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color, width: width),
        );
    final dark = ThemeData(useMaterial3: true, colorScheme: scheme);
    return dark.copyWith(
      switchTheme: _visibleSwitchTheme(true),
      scaffoldBackgroundColor: const Color(0xFF0F172A),
      textTheme: light.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      dividerColor: scheme.outline,
      inputDecorationTheme: light.inputDecorationTheme.copyWith(
        fillColor: scheme.surface,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: inputBorder(scheme.outline),
        enabledBorder: inputBorder(scheme.outline),
        disabledBorder: inputBorder(scheme.outline.withValues(alpha: 0.6)),
        focusedBorder: inputBorder(scheme.primary, 2),
        errorBorder: inputBorder(scheme.error),
        focusedErrorBorder: inputBorder(scheme.error, 2),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: light.filledButtonTheme.style?.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.12)
                : scheme.primary,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.38)
                : scheme.onPrimary,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: light.outlinedButtonTheme.style?.copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.38)
                : scheme.primary,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: light.textButtonTheme.style?.copyWith(
          foregroundColor: WidgetStatePropertyAll(scheme.primary),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _dashboardTheme(),
      child: _DashboardWorkspace(
        user: widget.user,
        onLogout: widget.onLogout,
        darkMode: _darkMode,
        onDarkModeChanged: (value) => setState(() => _darkMode = value),
      ),
    );
  }
}

class _DashboardWorkspace extends StatefulWidget {
  const _DashboardWorkspace({
    required this.user,
    required this.onLogout,
    required this.darkMode,
    required this.onDarkModeChanged,
  });

  final AuthUser user;
  final VoidCallback onLogout;
  final bool darkMode;
  final ValueChanged<bool> onDarkModeChanged;

  @override
  State<_DashboardWorkspace> createState() => _DashboardWorkspaceState();
}

class _DashboardWorkspaceState extends State<_DashboardWorkspace> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _accountButtonKey = GlobalKey();
  final _translationInput = TextEditingController();
  final _speechInput = TextEditingController();
  _Section _selectedSection = _Section.scanning;
  bool _cebuanoToEnglish = true;
  bool _documentHistoryEnabled = false;
  String _speechLanguage = 'Cebuano';
  SelectedScanImage? _selectedImage;

  Color get _brandBackground =>
      widget.darkMode ? const Color(0xFF082F2D) : const Color(0xFF104D49);

  @override
  void dispose() {
    _translationInput.dispose();
    _speechInput.dispose();
    super.dispose();
  }

  void _selectSection(_Section section) {
    setState(() => _selectedSection = section);
    _scaffoldKey.currentState?.closeDrawer();
  }

  void _goHome() {
    _scaffoldKey.currentState?.closeDrawer();
    widget.onLogout();
  }

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= 1000;
    return Scaffold(
      key: _scaffoldKey,
      appBar: desktop
          ? null
          : AppBar(
              backgroundColor: _brandBackground,
              surfaceTintColor: Colors.transparent,
              foregroundColor: Colors.white,
              title: Text(
                'bisayaON',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
      drawer: desktop
          ? null
          : Drawer(backgroundColor: _brandBackground, child: _buildSidebar()),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (desktop)
            Container(
              width: 246,
              decoration: BoxDecoration(
                color: _brandBackground,
                border: Border(
                  right: BorderSide(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
              ),
              child: _buildSidebar(),
            ),
          Expanded(child: TweenAnimationBuilder<double>(
            key: ValueKey(_selectedSection),
            tween: Tween(begin: 0.0, end: 1.0),
            duration: readerMotion(context),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Transform.translate(
              offset: Offset(0, 8 * (1 - value)), child: Opacity(opacity: value, child: child)),
            child: _buildSelectedPage(),
          )),
        ],
      ),
    );
  }

  Widget _buildSidebar() {
    return Material(color: _brandBackground, child: _buildSidebarContent());
  }

  Widget _buildSidebarContent() {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 24, 16, 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.document_scanner_outlined,
                      size: 28,
                      color: Colors.white,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'bisayaON',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 20),
                    child: Text(
                      'YOUR WORKSPACE',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.3,
                      ),
                    ),
                  ),
                  _sidebarItem(
                    'Image Scanning',
                    Icons.document_scanner_outlined,
                    _Section.scanning,
                  ),
                  _sidebarItem(
                    'Translation',
                    Icons.translate,
                    _Section.translation,
                  ),
                  _sidebarItem(
                    'Text-to-Speech',
                    Icons.volume_up_outlined,
                    _Section.speech,
                  ),
                  _sidebarItem(
                    'Document History',
                    Icons.history,
                    _Section.history,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.22)),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(children: [_buildAccountMenu()]),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountMenu() {
    return SizedBox(
      key: _accountButtonKey,
      width: double.infinity,
      child: TextButton(
        onPressed: _showAccountMenu,
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          overlayColor: Colors.white.withValues(alpha: 0.10),
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.white.withValues(alpha: 0.16),
              child: Icon(Icons.person_outline, color: Colors.white, size: 22),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.user.username,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAccountMenu() {
    final button = _accountButtonKey.currentContext?.findRenderObject();
    if (button is! RenderBox || !button.hasSize) return;
    final anchor = button.localToGlobal(Offset.zero);
    final menuWidth = button.size.width;

    showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.transparent,
      builder: (menuContext) => LayoutBuilder(
        builder: (context, constraints) {
          // The divider is 12 px above the button. Leave another 12 px
          // between that divider and the bottom of the popup.
          final bottom = (constraints.maxHeight - anchor.dy + 24)
              .clamp(12.0, constraints.maxHeight - 12)
              .toDouble();
          final width = menuWidth
              .clamp(0.0, constraints.maxWidth - 24)
              .toDouble();
          final left = anchor.dx
              .clamp(12.0, constraints.maxWidth - width - 12)
              .toDouble();
          return Stack(
            children: [
              Positioned(
                left: left,
                bottom: bottom,
                width: width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (constraints.maxHeight - bottom - 12)
                        .clamp(0.0, constraints.maxHeight)
                        .toDouble(),
                  ),
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    surfaceTintColor: Colors.transparent,
                    elevation: 8,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _accountMenuItem(
                            menuContext,
                            'Account',
                            Icons.person_outline,
                            () => _selectSection(_Section.account),
                          ),
                          _accountMenuItem(
                            menuContext,
                            'Settings',
                            Icons.settings_outlined,
                            () => _selectSection(_Section.settings),
                          ),
                          Divider(height: 16),
                          _accountMenuItem(
                            menuContext,
                            'Log out',
                            Icons.logout,
                            _goHome,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _accountMenuItem(
    BuildContext menuContext,
    String label,
    IconData icon,
    VoidCallback onPressed,
  ) {
    return TextButton(
      onPressed: () {
        Navigator.of(menuContext).pop();
        onPressed();
      },
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        minimumSize: Size(0, 56),
        padding: EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        shape: RoundedRectangleBorder(),
        textStyle: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 22,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          SizedBox(width: 12),
          Expanded(child: Text(label)),
        ],
      ),
    );
  }

  Widget _buildSpeechLanguageSelector() {
    return MenuAnchor(
      consumeOutsideTap: true,
      alignmentOffset: Offset(0, 8),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        backgroundColor: WidgetStatePropertyAll<Color>(
          Theme.of(context).colorScheme.surface,
        ),
        surfaceTintColor: WidgetStatePropertyAll<Color>(Colors.transparent),
        elevation: WidgetStatePropertyAll<double>(8),
        padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
          EdgeInsets.symmetric(vertical: 8),
        ),
        shape: WidgetStatePropertyAll<OutlinedBorder>(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Theme.of(context).colorScheme.outline),
          ),
        ),
      ),
      menuChildren: [
        for (final language in ['Cebuano', 'English'])
          SizedBox(
            width: 220,
            child: MenuItemButton(
              onPressed: () => setState(() => _speechLanguage = language),
              leadingIcon: Icon(
                _speechLanguage == language ? Icons.check : Icons.language,
                color: Theme.of(context).colorScheme.primary,
                size: 20,
              ),
              style: MenuItemButton.styleFrom(
                minimumSize: Size(220, 52),
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                textStyle: TextStyle(fontSize: 15),
              ),
              child: Text(language),
            ),
          ),
      ],
      builder: (context, controller, child) {
        return SizedBox(
          width: 220,
          child: OutlinedButton(
            onPressed: () {
              if (controller.isOpen) {
                controller.close();
              } else {
                controller.open();
              }
            },
            style: OutlinedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.surface,
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              side: BorderSide(color: Theme.of(context).colorScheme.outline),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.language,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(_speechLanguage, style: TextStyle(fontSize: 15)),
                ),
                Icon(Icons.keyboard_arrow_down, size: 20),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sidebarItem(String title, IconData icon, _Section section) {
    final selected = _selectedSection == section;
    return Padding(
      padding: EdgeInsets.only(bottom: 8),
      child: ListTile(
        selected: selected,
        selectedColor: const Color(0xFF123F39),
        selectedTileColor: const Color(0xFFC5F1D7),
        hoverColor: Colors.white.withValues(alpha: 0.08),
        textColor: Colors.white.withValues(alpha: 0.85),
        iconColor: Colors.white.withValues(alpha: 0.85),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: Icon(icon),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        onTap: () => _selectSection(section),
      ),
    );
  }

  Widget _buildSelectedPage() {
    switch (_selectedSection) {
      case _Section.scanning:
        return _buildScanning();
      case _Section.translation:
        return _buildTranslation();
      case _Section.speech:
        return _buildSpeech();
      case _Section.history:
        return _buildHistory();
      case _Section.settings:
        return _buildSettings();
      case _Section.account:
        return _buildAccount();
    }
  }

  Widget _page(String title, String description, Widget content) {
    final spacing = MediaQuery.sizeOf(context).width < 600 ? 20.0 : 40.0;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildPageHeader(title, description, spacing),
            Padding(
              padding: EdgeInsets.fromLTRB(spacing, 24, spacing, spacing),
              child: content,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageHeader(String title, String description, double spacing) {
    final theme = Theme.of(context);
    final icon = switch (_selectedSection) {
      _Section.scanning => Icons.document_scanner_outlined,
      _Section.translation => Icons.translate,
      _Section.speech => Icons.volume_up_outlined,
      _Section.history => Icons.history,
      _Section.account => Icons.person_outline,
      _Section.settings => Icons.settings_outlined,
    };
    final color = switch (_selectedSection) {
      _Section.translation => const Color(0xFF204854),
      _Section.speech => const Color(0xFF453A55),
      _Section.scanning => const Color(0xFF0C4540),
      _ => const Color(0xFF243E43),
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(spacing, 24, spacing, 0),
      child: ReaderSurface(color: color, child: Padding(
        padding: EdgeInsets.all(spacing < 30 ? 18 : 26),
        child: Row(children: [
          Container(width: 46, height: 52, decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: const Color(0xFFCCF3D8))),
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.headlineMedium?.copyWith(
              color: Colors.white, fontWeight: FontWeight.w800, letterSpacing: -1)),
            const SizedBox(height: 4),
            Text(description, style: const TextStyle(color: Color(0xFFDFECE6), height: 1.5)),
          ])),
        ]),
      )),
    );
  }

  Widget _columns(Widget left, Widget right) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              SizedBox(width: 24),
              Expanded(child: right),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, SizedBox(height: 24), right],
        );
      },
    );
  }

  Widget _buildScanning() {
    return _page(
      'Image Scanning',
      'Extract text from a sign or document, then review the result.',
      _columns(
        _buildImagePanel(),
        _WorkspacePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PanelHeading(
                icon: Icons.edit_note_outlined,
                title: 'Extracted text',
              ),
              const SizedBox(height: 18),
              _ReadingPlaceholder(
                icon: _selectedImage == null ? Icons.text_snippet_outlined : Icons.image_outlined,
                title: _selectedImage == null ? 'Waiting for an image' : 'Image selected',
                description: _selectedImage == null
                    ? 'Choose a sign or document to preview it in the workspace.'
                    : 'You can enlarge the image to read it. Text extraction is coming soon.',
              ),
              SizedBox(height: 20),
              FilledButton.icon(
                onPressed: null,
                icon: Icon(Icons.translate),
                label: Text('Send to Translation'),
              ),
              SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: null,
                icon: Icon(Icons.volume_up_outlined),
                label: Text('Read Aloud'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTranslation() {
    return _page(
      'Translation',
      'Type or paste text to translate between Cebuano and English.',
      _columns(
        _WorkspacePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PanelHeading(icon: Icons.edit_note_outlined, title: _cebuanoToEnglish ? 'Cebuano input' : 'English input'),
              SizedBox(height: 16),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Text(
                    _cebuanoToEnglish
                        ? 'Cebuano → English'
                        : 'English → Cebuano',
                  ),
                  IconButton(
                    tooltip: 'Swap translation languages',
                    onPressed: () =>
                        setState(() => _cebuanoToEnglish = !_cebuanoToEnglish),
                    icon: Icon(
                      Icons.swap_horiz,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 16),
              TextField(
                controller: _translationInput,
                minLines: 10,
                maxLines: 16,
                onChanged: (_) => setState(() {}),
                style: AppTheme.documentTextStyle.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  hintText: 'Type or paste your text here.',
                ),
              ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _translationInput,
                builder: (context, value, _) {
                  final text = value.text.trim();
                  final count = text.isEmpty ? 0 : text.split(RegExp(r'\s+')).length;
                  return Align(alignment: Alignment.centerRight, child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('$count word${count == 1 ? '' : 's'}', style: Theme.of(context).textTheme.bodySmall),
                  ));
                },
              ),
              SizedBox(height: 20),
              FilledButton.icon(
                onPressed: null,
                icon: Icon(Icons.translate),
                label: Text('Translate'),
              ),
              SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _translationInput.text.trim().isEmpty
                    ? null
                    : () {
                        _speechInput.text = _translationInput.text;
                        _speechLanguage = _cebuanoToEnglish
                            ? 'Cebuano'
                            : 'English';
                        _selectSection(_Section.speech);
                      },
                icon: Icon(Icons.volume_up_outlined),
                label: Text('Read Input Aloud'),
              ),
            ],
          ),
        ),
        _WorkspacePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PanelHeading(icon: Icons.translate, title: 'Translated text'),
              SizedBox(height: 20),
              Container(
                constraints: BoxConstraints(minHeight: 210),
                padding: EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
                child: Text(
                  'Your translation will appear here once translation is connected.',
                  style: AppTheme.documentTextStyle
                      .copyWith(color: Theme.of(context).colorScheme.onSurface)
                      .copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
              SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: null,
                icon: Icon(Icons.volume_up_outlined),
                label: Text('Read Translation Aloud'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpeech() {
    return _page(
      'Text-to-Speech',
      'Listen to text without uploading an image or translating it.',
      _WorkspacePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PanelHeading(
              icon: Icons.volume_up_outlined,
              title: 'Text to read aloud',
            ),
            SizedBox(height: 20),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              children: [Text('Text language'), _buildSpeechLanguageSelector()],
            ),
            SizedBox(height: 16),
            TextField(
              controller: _speechInput,
              minLines: 7,
              maxLines: 16,
              style: AppTheme.documentTextStyle.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
              ),
              decoration: InputDecoration(
                hintText: 'Type or paste the text you want to hear.',
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
                valueListenable: _speechInput,
                builder: (context, value, _) {
                  final text = value.text.trim();
                  final count = text.isEmpty ? 0 : text.split(RegExp(r'\s+')).length;
                  return Align(alignment: Alignment.centerRight, child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('$count word${count == 1 ? '' : 's'}', style: Theme.of(context).textTheme.bodySmall),
                  ));
                },
              ),
              SizedBox(height: 16),
            const Divider(),
            SizedBox(height: 12),
            FilledButton.icon(
              onPressed: null,
              icon: Icon(Icons.play_arrow),
              label: Text('Generate Audio'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistory() {
    return _page(
      'Document History',
      'Revisit your saved text and translations.',
      _WorkspacePanel(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              _ReadingPlaceholder(
                icon: Icons.history,
                title: _documentHistoryEnabled ? 'No saved documents yet.' : 'Document History is off.',
                description: _documentHistoryEnabled
                    ? 'History is enabled for this session. Saving will be available when processing is connected.'
                    : 'Open Settings to enable Document History for this session.',
              ),
              SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => _selectSection(
                  _documentHistoryEnabled ? _Section.scanning : _Section.settings,
                ),
                icon: Icon(_documentHistoryEnabled
                    ? Icons.document_scanner_outlined
                    : Icons.settings_outlined),
                label: Text(_documentHistoryEnabled ? 'Choose an image' : 'Open Settings'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSettings() {
    return _page(
      'Settings',
      'Adjust your reading workspace.',
      Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _WorkspacePanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PanelHeading(icon: Icons.tune, title: 'Personalization'),
                    SizedBox(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Default translation direction'),
                      subtitle: Text(
                        _cebuanoToEnglish
                            ? 'Current direction: Cebuano → English'
                            : 'Current direction: English → Cebuano',
                      ),
                      value: _cebuanoToEnglish,
                      onChanged: (value) =>
                          setState(() => _cebuanoToEnglish = value),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'This preference applies during your current session.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 24),
              _WorkspacePanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PanelHeading(
                      icon: Icons.dark_mode_outlined,
                      title: 'Appearance',
                    ),
                    SizedBox(height: 16),
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        _appearancePreview(false),
                        _appearancePreview(true),
                      ],
                    ),
                    SizedBox(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Dark Mode'),
                      subtitle: Text(
                        widget.darkMode
                            ? 'Dark appearance is on.'
                            : 'Light appearance is on.',
                      ),
                      value: widget.darkMode,
                      onChanged: widget.onDarkModeChanged,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Your appearance preference applies during this session.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 24),
              _WorkspacePanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PanelHeading(
                      icon: Icons.history,
                      title: 'Document History',
                    ),
                    SizedBox(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Enable Document History'),
                      subtitle: Text(
                        _documentHistoryEnabled
                            ? 'On for this session.'
                            : 'Off for this session.',
                      ),
                      value: _documentHistoryEnabled,
                      onChanged: (value) =>
                          setState(() => _documentHistoryEnabled = value),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'This preference resets when the app restarts. Document saving is not connected yet.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _appearancePreview(bool dark) {
    final selected = widget.darkMode == dark;
    final scheme = Theme.of(context).colorScheme;
    final previewSurface = dark ? Color(0xFF182434) : Colors.white;
    final previewBackground = dark ? Color(0xFF0F172A) : Color(0xFFF1F5F9);
    return Semantics(
      selected: selected,
      child: SizedBox(
        width: 180,
        child: Material(
          color: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: selected ? scheme.primary : scheme.outline,
              width: selected ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onDarkModeChanged(dark),
            child: Padding(
              padding: EdgeInsets.all(10),
              child: Column(
                children: [
                  ExcludeSemantics(
                    child: Container(
                      height: 82,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: previewBackground,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Container(width: 30, color: Color(0xFF104D49)),
                          Expanded(
                            child: Column(
                              children: [
                                Container(
                                  height: 20,
                                  color: dark
                                      ? Color(0xFF155E59)
                                      : AppTheme.primary,
                                ),
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.all(8),
                                    child: Column(
                                      children: [
                                        Expanded(
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: previewSurface,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                          ),
                                        ),
                                        SizedBox(height: 6),
                                        Expanded(
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: previewSurface,
                                              borderRadius:
                                                  BorderRadius.circular(4),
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
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        dark
                            ? Icons.dark_mode_outlined
                            : Icons.light_mode_outlined,
                        size: 18,
                        color: scheme.primary,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          dark ? 'Dark' : 'Light',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Icon(
                        selected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 19,
                        color: selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAccount() {
    return _page(
      'Account',
      'Manage your profile and sign-in details.',
      Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: AccountEditor(user: widget.user),
        ),
      ),
    );
  }

  Widget _buildImagePanel() {
    return _WorkspacePanel(
      child: ImageSelectionPanel(
        value: _selectedImage,
        onChanged: (image) => setState(() {
          _selectedImage = image;
        }),
      ),
    );
  }

}

class _WorkspacePanel extends StatelessWidget {
  _WorkspacePanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: .12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Theme.of(context).colorScheme.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: EdgeInsets.all(24), child: child),
      ),
    );
  }
}

class _PanelHeading extends StatelessWidget {
  _PanelHeading({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary
                .withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            color: Theme.of(context).colorScheme.primary,
            size: 24,
          ),
        ),
        SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _ReadingPlaceholder extends StatelessWidget {
  const _ReadingPlaceholder({required this.icon, required this.title, required this.description});
  final IconData icon;
  final String title;
  final String description;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(16)),
      child: Column(children: [
        CircleAvatar(backgroundColor: scheme.surface, child: Icon(icon, color: scheme.primary)),
        const SizedBox(height: 14),
        Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360),
          child: Text(description, textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5))),
      ]),
    );
  }
}
