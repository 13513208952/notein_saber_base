import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:path_to_regexp/path_to_regexp.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/locales.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/home.dart';
import 'package:stow/stow.dart';

const _blue = Color(0xff52a4f4);
const _background = Color(0xff1e1e1e);
const _line = Color(0xff333333);

String _label(
  BuildContext context,
  String english,
  String simplified,
  String traditional,
) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode != 'zh') return english;
  return locale.scriptCode == 'Hant' || locale.countryCode == 'TW'
      ? traditional
      : simplified;
}

Future<void> showReferenceSettings(BuildContext context) async {
  final router = GoRouter.maybeOf(context);
  final openAdvanced = await _showSettingsDialog<bool>(
    context,
    _ReferenceSettings(hasAdvancedSettings: router != null),
  );
  if (openAdvanced == true && context.mounted) {
    router?.push<void>(pathToFunction(RoutePaths.home)({
      'subpage': HomePage.settingsSubpage,
    }));
  }
}

Future<void> showReferenceToolbarSettings(BuildContext context) async {
  await _showSettingsDialog<void>(context, const _ReferenceToolbarSettings());
}

Future<T?> _showSettingsDialog<T>(BuildContext context, Widget child) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x88444444),
    transitionDuration: reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180),
    pageBuilder: (context, animation, secondaryAnimation) => SafeArea(
      child: Theme(
        data: ThemeData.dark(useMaterial3: true).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: _blue,
            surface: _background,
            onSurface: Color(0xffeeeeee),
          ),
        ),
        child: child,
      ),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      if (reduceMotion) return child;
      return FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: animation
              .drive(CurveTween(curve: const Cubic(.2, .75, .25, 1)))
              .drive(Tween(begin: const Offset(0, .04), end: Offset.zero)),
          child: child,
        ),
      );
    },
  );
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({required this.title, required this.body});

  final String title;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width <= 720
        ? size.width - 24
        : (size.width * .556).clamp(600.0, 872.0).toDouble();
    return Dialog(
      backgroundColor: _background,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: SizedBox(
        width: width,
        height: (size.height * .88).clamp(0.0, 862.0).toDouble(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
              child: Table(
                columnWidths: const {
                  0: FlexColumnWidth(),
                  1: FlexColumnWidth(2),
                  2: FlexColumnWidth(),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  TableRow(children: [
                    const SizedBox.shrink(),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 19),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xffeeeeee),
                          side: const BorderSide(color: Color(0xff666666)),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: Text(
                          MaterialLocalizations.of(context).closeButtonLabel,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xff171717)),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

class _ReferenceSettings extends StatelessWidget {
  const _ReferenceSettings({required this.hasAdvancedSettings});

  final bool hasAdvancedSettings;

  @override
  Widget build(BuildContext context) {
    final translations = Translations.of(context);
    final settings = translations.settings;
    final prefs = settings.prefLabels;
    final padding = MediaQuery.sizeOf(context).width <= 720 ? 18.0 : 42.0;
    return _SettingsSheet(
      title: translations.home.titles.settings,
      body: ListView(
        padding: EdgeInsets.fromLTRB(padding, 0, padding, 26),
        children: [
          _Section(_label(context, 'Document', '文档设置', '文件設定')),
          _SwitchRow(
            title: _label(
              context, 'Flip page number position', '页码位置翻转', '頁碼位置翻轉',
            ),
            pref: stows.editorFlipPageNumber,
          ),
          _SwitchRow(
            title: _label(
              context, 'Single-page scrolling', '单页滚动', '單頁捲動',
            ),
            pref: stows.editorSinglePageScroll,
          ),
          _SwitchRow(
            title: _label(
              context, 'Free paper movement', '纸张自由移动', '紙張自由移動',
            ),
            pref: stows.editorFreePaper,
          ),
          _SwitchRow(
            title: _label(
              context, 'Pull up to add a page', '上滑加页', '上滑新增頁面',
            ),
            pref: stows.editorPullToAddPage,
          ),
          _Section(_label(context, 'Tools', '工具设置', '工具設定')),
          _SwitchRow(
            title: _label(context, 'Pressure eraser', '压感橡皮', '壓感橡皮擦'),
            pref: stows.editorEraserPressure,
          ),
          _SwitchRow(
            title: prefs.autoStraightenLines,
            pref: stows.autoStraightenLines,
          ),
          _SwitchRow(
            title: prefs.disableEraserAfterUse,
            pref: stows.disableEraserAfterUse,
          ),
          _Section(_label(context, 'Appearance', '外观设置', '外觀設定')),
          _SwitchRow(
            title: prefs.editorToolbarShowInFullscreen,
            pref: stows.editorToolbarShowInFullscreen,
          ),
          _SwitchRow(
            title: _label(
              context, 'Quick pen/finger switch', '笔/手指快速切换', '筆／手指快速切換',
            ),
            pref: stows.hideFingerDrawingToggle,
            inverted: true,
          ),
          _ControlRow(
            title: prefs.appTheme,
            control: ValueListenableBuilder<ThemeMode>(
              valueListenable: stows.appTheme,
              builder: (context, theme, _) => SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: const Icon(Icons.light_mode_outlined),
                    tooltip: settings.themeModes.light,
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: const Icon(Icons.dark_mode_outlined),
                    tooltip: settings.themeModes.dark,
                  ),
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: const Icon(Icons.brightness_auto_outlined),
                    tooltip: settings.themeModes.system,
                  ),
                ],
                selected: {theme},
                onSelectionChanged: (selection) {
                  stows.appTheme.value = selection.single;
                },
              ),
            ),
          ),
          _SwitchRow(title: prefs.editorAutoInvert, pref: stows.editorAutoInvert),
          _ControlRow(
            title: prefs.locale,
            control: ValueListenableBuilder<String>(
              valueListenable: stows.locale,
              builder: (context, locale, _) {
                final names = {
                  '': settings.systemLanguage,
                  for (final locale in AppLocaleUtils.supportedLocales)
                    locale.toLanguageTag(): localeNames[locale.toLanguageTag()] ??
                        locale.toLanguageTag(),
                };
                return DropdownButton<String>(
                  isExpanded: true,
                  value: names.containsKey(locale) ? locale : '',
                  items: [
                    for (final entry in names.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(
                          entry.value,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (locale) {
                    if (locale != null) stows.locale.value = locale;
                  },
                );
              },
            ),
          ),
          if (FlavorConfig.appStore.isEmpty ||
              stows.shouldCheckForUpdates.value !=
                  stows.shouldCheckForUpdates.defaultValue)
            _SwitchRow(
              title: prefs.shouldCheckForUpdates,
              pref: stows.shouldCheckForUpdates,
            ),
          _Section(_label(context, 'Gestures', '手势设置', '手勢設定')),
          _SwitchRow(
            title: _label(context, 'Draw with a finger', '手指书写', '手指書寫'),
            pref: stows.editorFingerDrawing,
          ),
          if (hasAdvancedSettings)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(_label(
                  context, 'Advanced settings', '高级设置', '進階設定',
                )),
              ),
            ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 23, bottom: 16),
    child: Semantics(
      header: true,
      child: Row(children: [
        const Icon(Icons.tune, color: _blue, size: 19),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(color: _blue, fontSize: 17),
          ),
        ),
      ]),
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.pref,
    this.inverted = false,
  });

  final String title;
  final Stow<dynamic, bool, dynamic> pref;
  final bool inverted;

  @override
  Widget build(BuildContext context) => Column(children: [
    const Divider(height: 1, color: _line),
    ValueListenableBuilder<bool>(
      valueListenable: pref,
      builder: (context, value, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        value: value != inverted,
        onChanged: (enabled) => pref.value = enabled != inverted,
      ),
    ),
  ]);
}

class _ControlRow extends StatelessWidget {
  const _ControlRow({required this.title, required this.control});

  final String title;
  final Widget control;

  @override
  Widget build(BuildContext context) => Column(children: [
    const Divider(height: 1, color: _line),
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.bodyLarge),
        ),
        const SizedBox(width: 12),
        Flexible(
          flex: 2,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: control,
          ),
        ),
      ]),
    ),
  ]);
}

const _toolbarItems = {
  'documents': (Icons.folder_open_outlined, 'Documents', '文档列表', '文件列表'),
  'grid': (Icons.grid_view_outlined, 'Page thumbnails', '平铺缩略图', '平鋪縮圖'),
  'hand': (Icons.pan_tool_outlined, 'Pan paper', '拖动纸张', '拖動紙張'),
  'undo': (Icons.undo, 'Undo', '撤销', '復原'),
  'redo': (Icons.redo, 'Redo', '重做', '重做'),
  'pens': (Icons.draw_outlined, 'Pens', '笔盒', '筆盒'),
  'text': (Icons.text_fields, 'Text', '文本框', '文字方塊'),
  'image': (Icons.add_photo_alternate_outlined, 'Image', '图片', '圖片'),
  'fullscreen': (Icons.fullscreen, 'Fullscreen', '全屏模式', '全螢幕模式'),
  'addPage': (Icons.note_add_outlined, 'Add page', '新增页面', '新增頁面'),
  'paper': (Icons.description_outlined, 'Change template', '更换模板', '更換範本'),
  'overview': (Icons.view_sidebar_outlined, 'Page overview', '页面概览', '頁面總覽'),
};

final referenceToolbarActions = Map<String, String>.unmodifiable({
  for (final entry in _toolbarItems.entries) entry.key: entry.value.$2,
});

List<String> get referenceToolbarActionOrder => {
  ...stows.editorActionOrder.value.split(',').where(_toolbarItems.containsKey),
  ..._toolbarItems.keys,
}.toList();

Set<String> get referenceHiddenToolbarActions => stows.editorHiddenActions.value
    .split(',')
    .where(_toolbarItems.containsKey)
    .toSet();

class _ReferenceToolbarSettings extends StatelessWidget {
  const _ReferenceToolbarSettings();

  static final _preferences = Listenable.merge([
    stows.editorActionOrder,
    stows.editorHiddenActions,
  ]);

  void _moveBy(String id, int offset) {
    final order = referenceToolbarActionOrder;
    final from = order.indexOf(id);
    if (from >= 0) _move(order, from, from + offset);
  }
  void _move(List<String> order, int from, int to) {
    if (to == from || to < 0 || to >= order.length) return;
    final id = order.removeAt(from);
    order.insert(to, id);
    stows.editorActionOrder.value = order.join(',');
  }

  @override
  Widget build(BuildContext context) => _SettingsSheet(
    title: _label(context, 'Toolbar settings', '工具栏设置', '工具列設定'),
    body: ListenableBuilder(
      listenable: _preferences,
      builder: (context, _) {
        final order = referenceToolbarActionOrder;
        final hidden = referenceHiddenToolbarActions;
        return ReorderableListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          buildDefaultDragHandles: false,
          itemCount: order.length,
          onReorder: (from, to) => _move(order, from, from < to ? to - 1 : to),
          itemBuilder: (context, index) {
            final id = order[index];
            final (icon, english, simplified, traditional) = _toolbarItems[id]!;
            final isHidden = hidden.contains(id);
            final title = _label(context, english, simplified, traditional);
            final moveUp = _label(context, 'Move up', '上移', '上移');
            final moveDown = _label(context, 'Move down', '下移', '下移');
            return ListTile(
              key: ValueKey(id),
              leading: Icon(icon),
              title: Text(title),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: isHidden
                        ? _label(context, 'Show $title', '显示$title', '顯示$title')
                        : _label(context, 'Hide $title', '隐藏$title', '隱藏$title'),
                    icon: Icon(
                      isHidden
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                    onPressed: () {
                      final hidden = referenceHiddenToolbarActions;
                      if (!hidden.remove(id)) hidden.add(id);
                      stows.editorHiddenActions.value = hidden.join(',');
                    },
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: PopupMenuButton<int>(
                      tooltip: _label(
                        context,
                        'Reorder $title',
                        '调整$title顺序',
                        '調整$title順序',
                      ),
                      icon: const Icon(Icons.drag_handle),
                      onSelected: (offset) => _moveBy(id, offset),
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: -1,
                          enabled: index > 0,
                          child: Text(moveUp),
                        ),
                        PopupMenuItem(
                          value: 1,
                          enabled: index < order.length - 1,
                          child: Text(moveDown),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}
