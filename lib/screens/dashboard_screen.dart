import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/reader_surface.dart';
import '../widgets/workspace_ui.dart';
import '../services/auth_service.dart';
import '../services/scan_settings_store.dart' as scanSettings;
import '../widgets/unload_guard.dart';
import '../widgets/account_editor.dart';
import '../widgets/image_selection_panel.dart';
import '../widgets/document_history_panel.dart';
import '../widgets/speech_audio_player.dart';
import '../widgets/saved_translations_panel.dart';

enum _Section { scanning, translation, history, settings, account }

enum _ScanKind { signage, document }

enum _ScanPhase { idle, ready, processing, success, noText, failed }

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.user,
    required this.onLogout,
  });

  final AuthUser user;
  final VoidCallback onLogout;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _darkMode = false;
  UserPreferences? _preferences;
  String? _preferencesError;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    setState(() => _preferencesError = null);
    try {
      final prefs = await AuthService.instance.getPreferences();
      if (mounted)
        setState(() {
          _preferences = prefs;
          _darkMode = prefs.darkMode;
        });
    } catch (e) {
      if (mounted)
        setState(
          () => _preferencesError = e is AuthException
              ? e.message
              : 'Could not load preferences.',
        );
    }
  }

  ThemeData _dashboardTheme() =>
      _darkMode ? AppTheme.darkTheme : AppTheme.lightTheme;

  @override
  Widget build(BuildContext context) {
    if (_preferences == null)
      return Scaffold(
        body: Center(
          child: _preferencesError == null
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_preferencesError!),
                    TextButton(
                      onPressed: _loadPreferences,
                      child: const Text('Retry'),
                    ),
                    TextButton(
                      onPressed: widget.onLogout,
                      child: const Text('Log out'),
                    ),
                  ],
                ),
        ),
      );
    return Theme(
      data: _dashboardTheme(),
      child: _DashboardWorkspace(
        user: widget.user,
        onLogout: widget.onLogout,
        initialPreferences: _preferences!,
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
    required this.initialPreferences,
    required this.darkMode,
    required this.onDarkModeChanged,
  });

  final AuthUser user;
  final VoidCallback onLogout;
  final UserPreferences initialPreferences;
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
  bool _documentHistoryEnabled = true;
  bool _defaultCebuanoToEnglish = true;
  bool _savingPreferences = false;
  String? _preferencesMessage;
  bool _saveTranslationHistory = false;
  bool _saveScanImages = false;
  int _scanSettingsRevision = 0;
  bool _lastTranslationSaved = false;
  final _edited = TextEditingController();
  OcrDocument? _document;
  bool _working = false;
  bool _extracting = false;
  _ScanPhase _scanPhase = _ScanPhase.idle;
  bool _scanMessageIsError = false;
  int _imageRevision = 0;
  bool _fromHistory = false;
  _ScanKind _scanKind = _ScanKind.signage;
  int _historyRevision = 0;
  int _translationRevision = 0;
  int _documentTranslationVersion = 0;
  bool _documentTranslating = false;
  TranslationResult? _documentTranslation;
  String? _documentTranslationError;
  String? _scanMessage;
  TranslationResult? _translation;
  Uint8List? _speechBytes;
  String? _speechSource;
  String? _translationError;
  String? _speechError;
  bool _translating = false;
  bool _generatingSpeech = false;
  int _translationVersion = 0;
  int _speechVersion = 0;
  String _lastTranslationText = '';
  String _lastSpeechText = '';
  SelectedScanImage? _selectedImage;

  bool get _dirty => _document != null && _edited.text != _document!.editedText;
  bool _watchingUnload = false;
  bool _confirming = false;
  late final UnloadGuard _unloadGuard = UnloadGuard(() => _dirty);

  @override
  void initState() {
    super.initState();
    _defaultCebuanoToEnglish = widget.initialPreferences.cebuanoToEnglish;
    _cebuanoToEnglish = _defaultCebuanoToEnglish;
    _documentHistoryEnabled = widget.initialPreferences.showHistory;
    _loadScanSettings();
    _edited.addListener(_syncUnloadGuard);
    _translationInput.addListener(_translationChanged);
    _speechInput.addListener(_speechChanged);
  }

  String get _scanSettingsKey =>
      'bisayaON.scan_settings.v1:${AuthService.baseUrl}:${widget.user.id}';

  Future<void> _loadScanSettings() async {
    final revision = _scanSettingsRevision;
    try {
      final images = await scanSettings.readScanSetting(
        '$_scanSettingsKey.images',
      );
      final translations = await scanSettings.readScanSetting(
        '$_scanSettingsKey.translations',
      );
      if (mounted && revision == _scanSettingsRevision)
        setState(() {
          _saveScanImages = images == 'true';
          _saveTranslationHistory = translations == 'true';
        });
    } catch (_) {
      // Browser storage can be unavailable in a private or restricted context.
    }
  }

  void _setScanSetting(String kind, bool value) {
    _scanSettingsRevision++;
    setState(() {
      if (kind == 'images') {
        _saveScanImages = value;
      } else {
        _saveTranslationHistory = value;
      }
    });
    try {
      scanSettings
          .writeScanSetting('$_scanSettingsKey.$kind', '$value')
          .catchError((Object _) {});
    } catch (_) {
      // The choice still applies for the current session.
    }
  }

  void _onEditedTextChanged() {
    setState(() {
      _documentTranslationVersion++;
      _documentTranslation = null;
      _documentTranslationError = null;
      if (_speechSource?.startsWith('document-') ?? false) {
        _speechVersion++;
        _speechSource = null;
        _speechBytes = null;
        _speechError = null;
      }
    });
  }

  void _translationChanged() {
    if (_translationInput.text == _lastTranslationText) return;
    _lastTranslationText = _translationInput.text;
    _lastTranslationSaved = false;
    setState(() {
      _translationVersion++;
      _translation = null;
      _translationError = null;
      if (_speechSource == 'translation-result') {
        _speechVersion++;
        _speechSource = null;
        _speechBytes = null;
        _speechError = null;
      }
    });
  }

  void _speechChanged() {
    if (_speechInput.text == _lastSpeechText) return;
    _lastSpeechText = _speechInput.text;
    setState(() {
      _speechVersion++;
      _speechBytes = null;
      _speechError = null;
    });
  }

  void _setTranslationDirection(bool cebuanoToEnglish) {
    setState(() {
      _cebuanoToEnglish = cebuanoToEnglish;
      _translationVersion++;
      _translation = null;
      _translationError = null;
      if (_speechSource == 'translation-result') {
        _speechVersion++;
        _speechSource = null;
        _speechBytes = null;
        _speechError = null;
      }
    });
  }

  Future<void> _translate() async {
    if (_translating) return;
    final version = _translationVersion;
    final save = _saveTranslationHistory;
    setState(() {
      _translating = true;
      _lastTranslationSaved = false;
      _translationError = null;
      _translation = null;
    });
    try {
      final result = await AuthService.instance.translateText(
        text: _translationInput.text,
        sourceLanguage: _cebuanoToEnglish ? 'ceb' : 'en',
        targetLanguage: _cebuanoToEnglish ? 'en' : 'ceb',
        saveHistory: save,
      );
      if (mounted && version == _translationVersion) {
        setState(() {
          _translation = result;
          _lastTranslationSaved = save;
          if (save) _translationRevision++;
        });
      }
    } on AuthException catch (error) {
      if (mounted && version == _translationVersion) {
        setState(() => _translationError = error.message);
      }
    } catch (_) {
      if (mounted && version == _translationVersion) {
        setState(
          () => _translationError =
              'Translation is unavailable right now. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<void> _generateSpeech() async {
    if (_generatingSpeech) return;
    final version = _speechVersion;
    setState(() {
      _generatingSpeech = true;
      _speechError = null;
      _speechBytes = null;
    });
    try {
      final bytes = await AuthService.instance.generateSpeech(
        _speechInput.text,
      );
      if (mounted && version == _speechVersion) {
        setState(() => _speechBytes = bytes);
      }
    } on AuthException catch (error) {
      if (mounted && version == _speechVersion) {
        setState(() => _speechError = error.message);
      }
    } catch (_) {
      if (mounted && version == _speechVersion) {
        setState(
          () => _speechError =
              'Speech is unavailable right now. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _generatingSpeech = false);
    }
  }

  Future<void> _readAloud(String text, String source) async {
    _speechSource = source;
    _speechInput.text = text;
    await _generateSpeech();
  }

  Future<void> _translateDocument(OcrDocument record) async {
    if (_documentTranslating || _working || _edited.text.trim().isEmpty) return;
    if (_dirty) {
      await _saveEdits();
      if (!mounted || _dirty) return;
    }
    final current = _document;
    if (current == null || current.id != record.id) return;
    final text = _edited.text;
    final version = ++_documentTranslationVersion;
    setState(() {
      _documentTranslating = true;
      _documentTranslationError = null;
      _documentTranslation = null;
    });
    try {
      final result = await AuthService.instance.translateText(
        text: text,
        sourceLanguage: 'en',
        targetLanguage: 'ceb',
        saveHistory: _saveTranslationHistory,
        documentId: _saveTranslationHistory ? current.id : null,
      );
      if (mounted && version == _documentTranslationVersion) {
        setState(() {
          _documentTranslation = result;
          if (_saveTranslationHistory) _translationRevision++;
        });
      }
    } on AuthException catch (error) {
      if (mounted && version == _documentTranslationVersion) {
        setState(() => _documentTranslationError = error.message);
      }
    } catch (_) {
      if (mounted && version == _documentTranslationVersion) {
        setState(
          () => _documentTranslationError =
              'Translation is unavailable right now. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _documentTranslating = false);
    }
  }

  Widget _toolError(String message) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: FeedbackBanner(message: message, error: true),
  );

  void _syncUnloadGuard() {
    if (_dirty == _watchingUnload) return;
    _watchingUnload = _dirty;
    if (_watchingUnload) {
      _unloadGuard.start();
    } else {
      _unloadGuard.stop();
    }
  }

  void _resetEditor() {
    _fromHistory = false;
    _document = null;
    _documentTranslationVersion++;
    _documentTranslation = null;
    _documentTranslationError = null;
    _speechVersion++;
    _speechSource = null;
    _speechBytes = null;
    _selectedImage = null;
    _scanMessage = null;
    _scanPhase = _ScanPhase.idle;
    _scanMessageIsError = false;
    _imageRevision++;
    _edited.clear();
    _syncUnloadGuard();
  }

  Color get _brandBackground => Theme.of(context).colorScheme.surface;

  @override
  void dispose() {
    if (_watchingUnload) _unloadGuard.stop();
    _edited.removeListener(_syncUnloadGuard);
    _edited.dispose();
    _translationInput.removeListener(_translationChanged);
    _speechInput.removeListener(_speechChanged);
    _translationInput.dispose();
    _speechInput.dispose();
    super.dispose();
  }

  Future<void> _selectSection(_Section section, {VoidCallback? onLeave}) async {
    _scaffoldKey.currentState?.closeDrawer();
    final releasesEditor =
        _fromHistory ||
        section == _Section.scanning ||
        (_selectedSection == _Section.scanning && _document != null);
    if ((_working || _documentTranslating) && releasesEditor) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please wait for the current request to finish.'),
        ),
      );
      return;
    }
    if (releasesEditor && !await _allowDiscard()) return;
    if (!mounted) return;
    setState(() {
      onLeave?.call();
      if (releasesEditor) _resetEditor();
      _selectedSection = section;
    });
  }

  Future<void> _goHome() async {
    _scaffoldKey.currentState?.closeDrawer();
    if (await _allowDiscard() && mounted) widget.onLogout();
  }

  Future<void> _onBack() async {
    if (_fromHistory) {
      await _selectSection(_Section.history);
      return;
    }
    if (!await _allowDiscard() || !mounted) return;
    setState(_resetEditor);
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      navigator.pushNamedAndRemoveUntil('/', (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= 1000;
    return PopScope(
      canPop: !_fromHistory && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        appBar: desktop
            ? null
            : AppBar(
                backgroundColor: _brandBackground,
                surfaceTintColor: Colors.transparent,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                title: Text(
                  'bisayaON',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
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
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                child: _buildSidebar(),
              ),
            Expanded(
              child: TweenAnimationBuilder<double>(
                key: ValueKey(_selectedSection),
                tween: Tween(begin: 0.0, end: 1.0),
                duration: readerMotion(context),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) => Transform.translate(
                  offset: Offset(0, 8 * (1 - value)),
                  child: Opacity(opacity: value, child: child),
                ),
                child: _buildSelectedPage(),
              ),
            ),
          ],
        ),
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
                child: const BrandMark(),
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
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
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
                    'Document History',
                    Icons.history,
                    _Section.history,
                  ),
                ],
              ),
            ),
          ),
          Divider(
            height: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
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
          foregroundColor: Theme.of(context).colorScheme.onSurface,
          overlayColor: Theme.of(context).colorScheme.primary
              .withValues(alpha: .06),
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              child: Icon(
                Icons.person_outline,
                color: Theme.of(context).colorScheme.onSurface,
                size: 22,
              ),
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

  Widget _sidebarItem(String title, IconData icon, _Section section) {
    final selected = _selectedSection == section;
    return Padding(
      padding: EdgeInsets.only(bottom: 8),
      child: ListTile(
        selected: selected,
        selectedColor: Theme.of(context).colorScheme.onSecondaryContainer,
        selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
        hoverColor: Theme.of(context).colorScheme.primary
            .withValues(alpha: .05),
        textColor: Theme.of(context).colorScheme.onSurfaceVariant,
        iconColor: Theme.of(context).colorScheme.onSurfaceVariant,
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
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1500),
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
        ),
      ),
    );
  }

  Widget _buildPageHeader(String title, String description, double spacing) {
    final icon = switch (_selectedSection) {
      _Section.scanning => Icons.document_scanner_outlined,
      _Section.translation => Icons.translate,
      _Section.history => Icons.history,
      _Section.account => Icons.person_outline,
      _Section.settings => Icons.settings_outlined,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(spacing, 36, spacing, 4),
      child: PageIntro(title: title, description: description, icon: icon),
    );
  }

  Widget _columns(Widget left, Widget right) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 840) {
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

  Future<bool> _allowDiscard() async {
    if (!_dirty) return true;
    if (_confirming) return false;
    _confirming = true;
    try {
      return await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('Discard unsaved corrections?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog, false),
                  child: const Text('Keep editing'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('Discard'),
                ),
              ],
            ),
          ) ==
          true;
    } finally {
      _confirming = false;
    }
  }

  Future<void> _selectImage(SelectedScanImage? image) async {
    if (_working || _documentTranslating || !await _allowDiscard() || !mounted)
      return;
    setState(() {
      _selectedImage = image;
      _imageRevision++;
      _scanPhase = image == null ? _ScanPhase.idle : _ScanPhase.ready;
      _scanMessageIsError = false;
      _fromHistory = false;
      _document = null;
      _documentTranslationVersion++;
      _documentTranslation = null;
      _documentTranslationError = null;
      _speechVersion++;
      _speechSource = null;
      _speechBytes = null;
      _scanMessage = null;
      _edited.clear();
    });
  }

  Future<void> _selectScanKind(_ScanKind kind) async {
    if (_scanKind == kind ||
        _working ||
        _documentTranslating ||
        !await _allowDiscard() ||
        !mounted)
      return;
    setState(() {
      _scanKind = kind;
      _imageRevision++;
      _scanPhase = _selectedImage == null ? _ScanPhase.idle : _ScanPhase.ready;
      _document = null;
      _fromHistory = false;
      _documentTranslationVersion++;
      _documentTranslation = null;
      _documentTranslationError = null;
      _speechVersion++;
      _speechSource = null;
      _speechBytes = null;
      _speechError = null;
      _scanMessage = null;
      _scanMessageIsError = false;
      _edited.clear();
    });
  }

  Future<void> _extract() async {
    final image = _selectedImage;
    if (_working || image == null || _document != null) return;
    final revision = _imageRevision;
    final requestedKind = _scanKind;
    OcrDocument? scanned;
    setState(() {
      _working = true;
      _extracting = true;
      _scanPhase = _ScanPhase.processing;
      _scanMessage = null;
      _scanMessageIsError = false;
    });
    try {
      final result = await AuthService.instance.extractDocument(
        image.name,
        image.bytes,
        storeImage: _saveScanImages,
        scanType: requestedKind.name,
      );
      if (!mounted || revision != _imageRevision || requestedKind != _scanKind)
        return;
      setState(() {
        _document = result;
        _edited.text = result.editedText;
        _historyRevision++;
        _scanPhase = result.editedText.trim().isEmpty
            ? _ScanPhase.noText
            : _ScanPhase.success;
        _scanMessage = null;
      });
      if (_scanPhase == _ScanPhase.success) scanned = result;
    } catch (error) {
      if (mounted && revision == _imageRevision)
        setState(() {
          _scanPhase = _ScanPhase.failed;
          _scanMessageIsError = true;
          _scanMessage = _scanFailure(error);
        });
    } finally {
      if (mounted)
        setState(() {
          _working = false;
          _extracting = false;
        });
    }
    if (scanned != null && mounted && _document?.id == scanned.id) {
      await _translateDocument(scanned);
    }
  }

  String _scanFailure(Object error) {
    if (error is AuthException) {
      if (error.statusCode == 413)
        return 'This image is too large. Choose a smaller one.';
      if (error.statusCode == 415 || error.statusCode == 400) {
        return 'This image could not be read. Try another JPG, PNG or WebP image.';
      }
      if (error.statusCode == 422)
        return 'This image could not be processed. Try another image.';
      if (error.statusCode == 429)
        return 'Too many requests. Wait a moment and try again.';
      if (error.statusCode != null && error.statusCode! >= 500) {
        return 'Scanning is temporarily unavailable. Please try again.';
      }
      return error.message;
    }
    return 'We could not scan this image. Please try again.';
  }

  Future<void> _saveEdits() async {
    final current = _document;
    if (_working || current == null || current.editedText == _edited.text)
      return;
    setState(() {
      _working = true;
      _scanMessage = null;
    });
    try {
      final updated = await AuthService.instance.saveDocumentText(
        current.id,
        _edited.text,
      );
      if (!mounted) return;
      setState(() {
        _document = updated;
        _edited.text = updated.editedText;
        _syncUnloadGuard();
        _scanMessage = 'Corrections saved.';
        _scanMessageIsError = false;
        _historyRevision++;
      });
    } catch (error) {
      if (mounted)
        setState(() {
          _scanMessage = documentError(error);
          _scanMessageIsError = true;
        });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _openDocument(OcrDocument row) async {
    if (_working) return;
    if (!await _allowDiscard() || !mounted) return;
    setState(() => _working = true);
    try {
      final record = await AuthService.instance.readDocument(row.id);
      if (!mounted || _selectedSection != _Section.history) return;
      setState(() {
        _documentTranslationVersion++;
        _documentTranslation = null;
        _documentTranslationError = null;
        _speechVersion++;
        _speechSource = null;
        _speechBytes = null;
        _document = record;
        _edited.text = record.editedText;
        _selectedImage = null;
        _fromHistory = true;
        _scanMessage = null;
      });
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(documentError(error))));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteDocument(OcrDocument row) async {
    if (_working) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Delete ${row.title}?'),
        content: Text(
          row.imageStored
              ? 'This deletes the history record, its OCR text and its stored original image.'
              : 'This deletes the history record and its OCR text.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _working) return;
    setState(() => _working = true);
    try {
      await AuthService.instance.deleteDocument(row.id);
      if (!mounted) return;
      setState(() {
        _historyRevision++;
        if (_document?.id == row.id) {
          _document = null;
          _fromHistory = false;
          _selectedImage = null;
          _scanMessage = null;
          _edited.clear();
        }
      });
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(documentError(error))));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Widget _buildScanning() => _page(
    'Image Scanning',
    'Scan, correct, translate and listen in one place.',
    _columns(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildImagePanel(),
          const SizedBox(height: 16),
          _buildEditor(_document),
        ],
      ),
      _buildDocumentTools(_document),
    ),
  );

  Widget _buildHistoryDetail(OcrDocument record) => _page(
    'Document History',
    'Review your saved document and its corrections.',
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _selectSection(_Section.history),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back to history'),
          ),
        ),
        const SizedBox(height: 12),
        _columns(
          _WorkspacePanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  record.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusPill(
                    record.scanTypeLabel,
                    positive: record.scanType != null,
                  ),
                ),
                const SizedBox(height: 16),
                if (record.imageStored)
                  StoredDocumentImage(key: ValueKey(record.id), id: record.id)
                else
                  const Text(
                    'Text-only document. No original image was stored.',
                  ),
              ],
            ),
          ),
          _buildEditor(record),
        ),
        const SizedBox(height: 24),
        _buildDocumentTools(record),
      ],
    ),
  );

  Widget _buildEditor(OcrDocument? record) => _WorkspacePanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PanelHeading(icon: Icons.edit_note_outlined, title: 'Extracted text'),
        const SizedBox(height: 18),
        if (record == null || _scanPhase == _ScanPhase.noText && !_fromHistory)
          _ReadingPlaceholder(
            icon: _scanPhase == _ScanPhase.noText
                ? Icons.search_off_outlined
                : _scanPhase == _ScanPhase.failed
                ? Icons.error_outline
                : _selectedImage == null
                ? Icons.text_snippet_outlined
                : Icons.image_outlined,
            title: _scanPhase == _ScanPhase.noText
                ? 'No text detected'
                : _scanPhase == _ScanPhase.failed
                ? 'Scan unsuccessful'
                : _extracting
                ? 'Reading your image…'
                : _selectedImage == null
                ? 'Waiting for an image'
                : 'Image selected',
            description: _scanPhase == _ScanPhase.noText
                ? 'Try another image or switch the scanning mode.'
                : _scanPhase == _ScanPhase.failed
                ? 'Your image is still here. You can try again.'
                : _selectedImage == null
                ? 'Choose a sign or document to preview it here.'
                : 'Ready to scan.',
          )
        else ...[
          if (_edited.text.runes.length > 180 ||
              record.originalText.runes.length > 180)
            _longTextPreview(record)
          else
            TextField(
              controller: _edited,
              readOnly: _working,
              minLines: 4,
              maxLines: 12,
              decoration: const InputDecoration(
                labelText: 'Extracted text',
                alignLabelWithHint: true,
              ),
              style: AppTheme.documentTextStyle.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
              ),
              onChanged: (_) {
                _onEditedTextChanged();
                setState(() => _scanMessage = null);
              },
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _working || _edited.text == record.editedText
                ? null
                : _saveEdits,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save corrections'),
          ),
          if (_edited.text.runes.length <= 180 &&
              record.originalText.runes.length <= 180)
            ExpansionTile(
              title: const Text('Original scan text'),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(record.originalText),
                ),
              ],
            ),
          for (final warning in record.scanWarnings)
            if (_scanWarning(warning) case final String message)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: FeedbackBanner(message: message),
              ),
        ],
        if (_scanMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: FeedbackBanner(
              message: _scanMessage!,
              error: _scanMessageIsError,
            ),
          ),
        if (_scanPhase == _ScanPhase.failed &&
            _selectedImage != null &&
            !_working)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: OutlinedButton.icon(
              onPressed: _extract,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ),
        if (_scanPhase == _ScanPhase.noText && !_fromHistory)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: OutlinedButton.icon(
              onPressed: () => _selectImage(null),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Choose another image'),
            ),
          ),
      ],
    ),
  );

  Widget _longTextPreview(OcrDocument record) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _working ? null : () => _showFullText(record),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Extracted text',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Icon(
                    Icons.open_in_full_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                _edited.text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.documentTextStyle.copyWith(
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'View and edit full text',
                style: TextStyle(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showFullText(OcrDocument record) => showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, refresh) => Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 760,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * .84,
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Extracted text',
                        style: Theme.of(dialogContext).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _edited,
                          minLines: 10,
                          maxLines: null,
                          readOnly: _working,
                          decoration: const InputDecoration(
                            alignLabelWithHint: true,
                            border: OutlineInputBorder(),
                          ),
                          style: AppTheme.documentTextStyle.copyWith(
                            color: Theme.of(dialogContext)
                                .colorScheme
                                .onSurface,
                          ),
                          onChanged: (_) {
                            _onEditedTextChanged();
                            setState(() => _scanMessage = null);
                            refresh(() {});
                          },
                        ),
                        const SizedBox(height: 12),
                        ExpansionTile(
                          title: const Text('Original scan text'),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: SelectableText(record.originalText),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Done'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed:
                          _working ||
                              _document?.id != record.id ||
                              _edited.text == _document?.editedText
                          ? null
                          : () async {
                              refresh(() {});
                              await _saveEdits();
                              if (dialogContext.mounted) refresh(() {});
                            },
                      icon: const Icon(Icons.save_outlined),
                      label: Text(_working ? 'Saving…' : 'Save corrections'),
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

  String? _scanWarning(String code) => switch (code) {
    'blurry_image' ||
    'unclear_image' => 'This image may be unclear. Check the extracted text.',
    'low_confidence' => 'Some words may need a closer look.',
    'possible_mode_mismatch' =>
      'This image may work better with the other scanning mode.',
    _ => null,
  };

  Widget _buildDocumentTools(OcrDocument? record) {
    final source = record == null ? null : 'document-${record.id}';
    final result = record == null ? null : _documentTranslation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WorkspacePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _PanelHeading(icon: Icons.translate, title: 'Translation'),
              const SizedBox(height: 12),
              if (_documentTranslating) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                const Text('Translating the extracted text…'),
              ] else if (result == null)
                _ReadingPlaceholder(
                  icon: Icons.translate,
                  title: _scanPhase == _ScanPhase.noText && !_fromHistory
                      ? 'No translation yet'
                      : record == null
                      ? 'Waiting for a scan'
                      : 'Translation not available yet',
                  description: _scanPhase == _ScanPhase.noText && !_fromHistory
                      ? 'Try another image to get a translation.'
                      : record == null
                      ? 'Choose an image and extract its text to translate it.'
                      : 'Try translating again.',
                )
              else ...[
                Text(
                  'Translated text',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    result.translatedText,
                    style: AppTheme.documentTextStyle.copyWith(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                if (_saveTranslationHistory) ...[
                  const SizedBox(height: 8),
                  const Text('Saved to translation history.'),
                ],
              ],
              if (_documentTranslationError != null)
                _toolError(_documentTranslationError!),
              if (record != null) ...[
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed:
                      _documentTranslating ||
                          _working ||
                          _edited.text.trim().isEmpty
                      ? null
                      : () => _translateDocument(record),
                  icon: const Icon(Icons.translate),
                  label: Text(
                    _documentTranslating ? 'Translating…' : 'Translate again',
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        _WorkspacePanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _PanelHeading(
                icon: Icons.volume_up_outlined,
                title: 'Text-to-Speech',
              ),
              const SizedBox(height: 14),
              if (record == null ||
                  _scanPhase == _ScanPhase.noText && !_fromHistory)
                _ReadingPlaceholder(
                  icon: Icons.volume_up_outlined,
                  title: _scanPhase == _ScanPhase.noText && !_fromHistory
                      ? 'No text to read aloud'
                      : 'Waiting for a scan',
                  description: _scanPhase == _ScanPhase.noText && !_fromHistory
                      ? 'Try another image to listen to its text.'
                      : 'Choose an image and extract its text to listen.',
                )
              else ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed:
                          _generatingSpeech || _edited.text.trim().isEmpty
                          ? null
                          : () => _readAloud(_edited.text.trim(), source!),
                      icon: const Icon(Icons.volume_up_outlined),
                      label: const Text('Listen to Cebuano OCR text'),
                    ),
                    if (result?.targetLanguage == 'ceb')
                      OutlinedButton.icon(
                        onPressed: _generatingSpeech
                            ? null
                            : () => _readAloud(result!.translatedText, source!),
                        icon: const Icon(Icons.record_voice_over_outlined),
                        label: const Text('Listen to translation'),
                      ),
                  ],
                ),
                if (_speechSource == source) _speechResult(),
              ],
            ],
          ),
        ),
        if (_fromHistory && record != null) ...[
          const SizedBox(height: 16),
          _WorkspacePanel(
            child: SavedTranslationsPanel(
              key: ValueKey('document-${record.id}-$_translationRevision'),
              documentId: record.id,
            ),
          ),
        ],
      ],
    );
  }

  Widget _speechResult() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_generatingSpeech) const LinearProgressIndicator(),
      if (_speechError != null) _toolError(_speechError!),
      if (_speechBytes != null) ...[
        const SizedBox(height: 16),
        SpeechAudioPlayer(bytes: _speechBytes!),
      ],
    ],
  );

  Widget _buildTranslation() {
    return _page(
      'Translation',
      'Type or paste text to translate between Cebuano and English.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _columns(
            _WorkspacePanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PanelHeading(
                    icon: Icons.edit_note_outlined,
                    title: _cebuanoToEnglish
                        ? 'Cebuano input'
                        : 'English input',
                  ),
                  SizedBox(height: 16),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(
                        _cebuanoToEnglish
                            ? 'Cebuano to English'
                            : 'English to Cebuano',
                      ),
                      IconButton(
                        tooltip: 'Swap translation languages',
                        onPressed: () =>
                            _setTranslationDirection(!_cebuanoToEnglish),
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
                    style: AppTheme.documentTextStyle.copyWith(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Type or paste your text here.',
                      helperText: 'Up to 20,000 characters.',
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _translationInput,
                    builder: (context, value, _) {
                      final text = value.text.trim();
                      final count = text.isEmpty
                          ? 0
                          : text.split(RegExp(r'\s+')).length;
                      return Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '$count word${count == 1 ? '' : 's'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      );
                    },
                  ),
                  SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed:
                        _translating || _translationInput.text.trim().isEmpty
                        ? null
                        : _translate,
                    icon: Icon(Icons.translate),
                    label: Text(_translating ? 'Translating…' : 'Translate'),
                  ),
                  if (_lastTranslationSaved && _translation != null)
                    const FeedbackBanner(
                      message: 'Translation saved to your history.',
                    ),
                  TextButton.icon(
                    onPressed: () => _selectSection(_Section.history),
                    icon: const Icon(Icons.history),
                    label: const Text(
                      'View saved translations in Document History',
                    ),
                  ),
                  if (_translationError != null) _toolError(_translationError!),
                ],
              ),
            ),
            _WorkspacePanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PanelHeading(
                    icon: Icons.translate,
                    title: 'Translated text',
                  ),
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
                    child: SelectionArea(
                      child: Text(
                        _translation?.translatedText ??
                            'Your translation will appear here.',
                        style: AppTheme.documentTextStyle
                            .copyWith(
                              color: Theme.of(context).colorScheme.onSurface,
                            )
                            .copyWith(
                              color: _translation == null
                                  ? Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant
                                  : Theme.of(context).colorScheme.onSurface,
                            ),
                      ),
                    ),
                  ),
                  SizedBox(height: 20),
                  OutlinedButton.icon(
                    onPressed: _translation?.targetLanguage == 'ceb'
                        ? () => _readAloud(
                            _translation!.translatedText,
                            'translation-result',
                          )
                        : null,
                    icon: Icon(Icons.volume_up_outlined),
                    label: Text('Read Translation Aloud'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Speech playback is available in Cebuano.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_speechSource == 'translation-result') _speechResult(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistory() {
    final record = _document;
    if (_fromHistory && record != null) return _buildHistoryDetail(record);
    return _page(
      'Document History',
      'Your documents and saved translations, together.',
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WorkspacePanel(
            child: _documentHistoryEnabled
                ? DocumentHistoryPanel(
                    key: ValueKey(_historyRevision),
                    busy: _working,
                    onOpen: _openDocument,
                    onDelete: _deleteDocument,
                    onScan: () => _selectSection(_Section.scanning),
                  )
                : Column(
                    children: [
                      const Text('History is hidden by your preferences.'),
                      TextButton(
                        onPressed: () => _selectSection(_Section.settings),
                        child: const Text('Open Settings'),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 24),
          _WorkspacePanel(
            child: SavedTranslationsPanel(
              key: ValueKey('translations-$_translationRevision'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _savePreferences() async {
    if (_savingPreferences) return;
    setState(() {
      _savingPreferences = true;
      _preferencesMessage = null;
    });
    try {
      await AuthService.instance.updatePreferences({
        'dark_mode': widget.darkMode,
        'default_translation_direction': _defaultCebuanoToEnglish
            ? 'ceb_to_en'
            : 'en_to_ceb',
        'show_document_history': _documentHistoryEnabled,
      });
      if (mounted)
        setState(
          () => _preferencesMessage = 'Preferences saved to your account.',
        );
    } catch (e) {
      if (mounted)
        setState(
          () => _preferencesMessage = e is AuthException
              ? e.message
              : 'Could not save preferences.',
        );
    } finally {
      if (mounted) setState(() => _savingPreferences = false);
    }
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
                        _defaultCebuanoToEnglish
                            ? 'Current direction: Cebuano to English'
                            : 'Current direction: English to Cebuano',
                      ),
                      value: _defaultCebuanoToEnglish,
                      onChanged: _savingPreferences
                          ? null
                          : (value) {
                              setState(() => _defaultCebuanoToEnglish = value);
                              _setTranslationDirection(value);
                            },
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Used when you open Translation.',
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
                      onChanged: _savingPreferences
                          ? null
                          : widget.onDarkModeChanged,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Choose the look that works for you.',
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
                      title: Text('Show document history'),
                      subtitle: Text(
                        _documentHistoryEnabled
                            ? 'History visible.'
                            : 'History hidden.',
                      ),
                      value: _documentHistoryEnabled,
                      onChanged: _savingPreferences
                          ? null
                          : (value) =>
                                setState(() => _documentHistoryEnabled = value),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Choose whether Document History appears in your workspace.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              _WorkspacePanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _PanelHeading(
                      icon: Icons.save_outlined,
                      title: 'Saving options',
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Keep original scan images'),
                      subtitle: const Text(
                        'Keep the original image alongside your scan.',
                      ),
                      value: _saveScanImages,
                      onChanged: (value) => _setScanSetting('images', value),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Save translations to history'),
                      subtitle: const Text(
                        'Find your past translations later.',
                      ),
                      value: _saveTranslationHistory,
                      onChanged: (value) =>
                          _setScanSetting('translations', value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _savingPreferences ? null : _savePreferences,
                icon: const Icon(Icons.save_outlined),
                label: Text(
                  _savingPreferences ? 'Saving…' : 'Save preferences',
                ),
              ),
              if (_preferencesMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: FeedbackBanner(message: _preferencesMessage!),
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
            onTap: _savingPreferences
                ? null
                : () => widget.onDarkModeChanged(dark),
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
        onChanged: _selectImage,
        locked: _working || _documentTranslating,
        extracting: _extracting,
        onExtract: _document == null ? _extract : null,
        scanTypeSelector: _scanTypeSelector(),
      ),
    );
  }

  Widget _scanTypeSelector() {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'What are you scanning?',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final segmentWidth = (constraints.maxWidth - 6) / 2;
            return Container(
              height: 48,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                border: Border.all(color: scheme.outline),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Stack(
                children: [
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    left: _scanKind == _ScanKind.signage ? 0 : segmentWidth,
                    width: segmentWidth,
                    top: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(21),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (final kind in _ScanKind.values)
                        Expanded(
                          child: Semantics(
                            selected: kind == _scanKind,
                            button: true,
                            child: InkWell(
                              onTap: _working || _documentTranslating
                                  ? null
                                  : () => _selectScanKind(kind),
                              borderRadius: BorderRadius.circular(21),
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      kind == _ScanKind.signage
                                          ? Icons.signpost_outlined
                                          : Icons.description_outlined,
                                      size: 18,
                                      color: kind == _scanKind
                                          ? scheme.onPrimary
                                          : scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        kind == _ScanKind.signage
                                            ? 'Signage'
                                            : 'Document',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: kind == _scanKind
                                              ? scheme.onPrimary
                                              : scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _WorkspacePanel extends StatelessWidget {
  const _WorkspacePanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 0,
        shadowColor: Colors.black.withValues(alpha: .12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width < 600 ? 20 : 28,
          ),
          child: child,
        ),
      ),
    );
  }
}

class _PanelHeading extends StatelessWidget {
  const _PanelHeading({required this.icon, required this.title});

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
  const _ReadingPlaceholder({
    required this.icon,
    required this.title,
    required this.description,
  });
  final IconData icon;
  final String title;
  final String description;
  @override
  Widget build(BuildContext context) =>
      EmptyState(icon: icon, title: title, description: description);
}
