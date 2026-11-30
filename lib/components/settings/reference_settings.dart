import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:path_to_regexp/path_to_regexp.dart';
import 'package:saber/data/locales.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/home.dart';
import 'package:stow/stow.dart';

const _blue = Color(0xff3399ee);
const _background = Color(0xff202020);
const _line = Color(0xff2c2c2c);

double _rowInset(BuildContext context) =>
    MediaQuery.sizeOf(context).width <= 720 ? 16 : 44;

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

Future<T?> _showSettingsDialog<T>(BuildContext context, Widget child) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0xbb383838),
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
        ? size.width
        : (size.width * .556).clamp(600.0, 872.0).toDouble();
    return Dialog(
      alignment: Alignment.bottomCenter,
      backgroundColor: _background,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12),
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      child: SizedBox(
        width: width,
        height: (size.height * .88).clamp(0.0, 862.0).toDouble(),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.only(
                top: 12,
                left: size.width <= 720 ? 12 : 24,
                right: size.width <= 720 ? 12 : 24,
              ),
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
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _blue,
                          side: const BorderSide(color: _blue, width: 1.5),
                          minimumSize: const Size(62, 24),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          textStyle: const TextStyle(fontSize: 13),
                          tapTargetSize: MaterialTapTargetSize.padded,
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
    return _SettingsSheet(
      title: translations.home.titles.settings,
      body: ListView(
        padding: const EdgeInsets.only(bottom: 26),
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
              builder: (context, theme, _) => Wrap(
                alignment: WrapAlignment.end,
                children: [
                  for (final (mode, icon, label) in [
                    (
                      ThemeMode.light,
                      Icons.light_mode_outlined,
                      settings.themeModes.light,
                    ),
                    (
                      ThemeMode.dark,
                      Icons.dark_mode_outlined,
                      settings.themeModes.dark,
                    ),
                    (
                      ThemeMode.system,
                      Icons.brightness_auto_outlined,
                      settings.themeModes.system,
                    ),
                  ])
                    IconButton(
                      tooltip: label,
                      isSelected: theme == mode,
                      icon: Icon(icon, size: 18),
                      style: IconButton.styleFrom(
                        backgroundColor: theme == mode ? _blue : _line,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(30, 30),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                        ),
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      onPressed: () => stows.appTheme.value = mode,
                    ),
                ],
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
                return PopupMenuButton<String>(
                  tooltip: prefs.locale,
                  initialValue: names.containsKey(locale) ? locale : '',
                  position: PopupMenuPosition.under,
                  itemBuilder: (context) => [
                    for (final entry in names.entries)
                      PopupMenuItem(value: entry.key, child: Text(entry.value)),
                  ],
                  onSelected: (locale) => stows.locale.value = locale,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            names[locale] ?? names['']!,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.chevron_right, size: 18),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          _Section(_label(context, 'Gestures', '手势设置', '手勢設定')),
          _SwitchRow(
            title: _label(context, 'Draw with a finger', '手指书写', '手指書寫'),
            pref: stows.editorFingerDrawing,
          ),
          if (hasAdvancedSettings)
            Container(
              padding: EdgeInsets.symmetric(horizontal: _rowInset(context)),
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
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _line)),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          _rowInset(context) - 14,
          10,
          _rowInset(context),
          10,
        ),
        child: Semantics(
          header: true,
          child: Row(children: [
            const Icon(Icons.tune, color: _blue, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(color: _blue, fontSize: 13),
              ),
            ),
          ]),
        ),
      ),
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
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: pref,
    builder: (context, value, _) {
      final enabled = value != inverted;
      void toggle() => pref.value = !value;

      return Semantics(
        label: title,
        toggled: enabled,
        onTap: toggle,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: toggle,
            child: _SettingRow(
              child: Row(children: [
                Expanded(child: Text(title)),
                const SizedBox(width: 12),
                _SwitchIndicator(enabled: enabled),
              ]),
            ),
          ),
        ),
      );
    },
  );
}

class _SwitchIndicator extends StatelessWidget {
  const _SwitchIndicator({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140);
    return SizedBox(
      width: 36,
      height: 20,
      child: Stack(children: [
        PositionedDirectional(
          start: 2,
          end: 2,
          top: 3,
          bottom: 3,
          child: AnimatedContainer(
            duration: duration,
            decoration: BoxDecoration(
              color: enabled ? const Color(0xff929292) : const Color(0xff505050),
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        AnimatedAlign(
          duration: duration,
          alignment: enabled
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: AnimatedContainer(
            duration: duration,
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: enabled ? const Color(0xfffafafa) : const Color(0xff333333),
              shape: BoxShape.circle,
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

class _ControlRow extends StatelessWidget {
  const _ControlRow({required this.title, required this.control});

  final String title;
  final Widget control;

  @override
  Widget build(BuildContext context) => _SettingRow(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final trailing = Align(
          alignment: AlignmentDirectional.centerEnd,
          child: control,
        );
        if (constraints.maxWidth < 320) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(title), trailing],
          );
        }
        return Row(children: [
          Expanded(child: Text(title)),
          const SizedBox(width: 12),
          Flexible(child: trailing),
        ]);
      },
    ),
  );
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: _rowInset(context)),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontSize: 13),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

const _toolbarItems = {
  'documents': (Icons.folder_open_outlined, 'Documents', '文档列表', '文件列表'),
  'grid': (Icons.grid_view_outlined, 'Page thumbnails', '平铺缩略图', '平鋪縮圖'),
  'hand': (Icons.draw_outlined, 'Writing input', '书写输入方式', '書寫輸入方式'),
  'undo': (Icons.undo, 'Undo', '撤销', '復原'),
  'redo': (Icons.redo, 'Redo', '重做', '重做'),
  'pens': (Icons.draw_outlined, 'Pens', '笔盒', '筆盒'),
  'text': (Icons.text_fields, 'Text', '文本框', '文字方塊'),
  'image': (Icons.add_photo_alternate_outlined, 'Image', '图片', '圖片'),
  'comment': (Icons.chat_bubble_outline, 'Page note', '页面备注', '頁面備註'),
  'fullscreen': (Icons.open_in_full, 'Fit page width', '适应页面宽度', '適應頁面寬度'),
  'split': (Icons.vertical_split_outlined, 'Split view', '分屏', '分割畫面'),
  'addPage': (Icons.note_add_outlined, 'Add page', '新增页面', '新增頁面'),
  'paper': (Icons.description_outlined, 'Change template', '更换模板', '更換範本'),
  'overview': (Icons.view_sidebar_outlined, 'Page overview', '页面概览', '頁面總覽'),
  'settings': (Icons.settings_outlined, 'Settings', '设置', '設定'),
};

List<String> get referenceToolbarActionOrder => {
  ...stows.editorActionOrder.value.split(',').where(_toolbarItems.containsKey),
  ..._toolbarItems.keys,
}.toList();

Set<String> get referenceHiddenToolbarActions => stows.editorHiddenActions.value
    .split(',')
    .where(_toolbarItems.containsKey)
    .toSet();

class ReferenceToolbarOptions extends StatelessWidget {
  const ReferenceToolbarOptions({super.key});

  static const _fixed = ['grid', 'undo', 'documents', 'hand', 'overview'];

  static final _preferences = Listenable.merge([
    stows.editorActionOrder,
    stows.editorHiddenActions,
  ]);

  void _move(List<String> order, int from, int to) {
    if (from < _fixed.length || to < _fixed.length || to == from || to >= order.length) return;
    final id = order.removeAt(from);
    order.insert(to, id);
    stows.editorActionOrder.value = order.join(',');
  }

  static List<String> _settingsOrder() => [
    ..._fixed,
    ...referenceToolbarActionOrder.where((id) => !_fixed.contains(id) && id != 'redo'),
  ];
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: _preferences,
      builder: (context, _) {
        final order = _settingsOrder();
        final hidden = referenceHiddenToolbarActions;
        return ReorderableListView.builder(
          padding: const EdgeInsets.only(bottom: 6),
          shrinkWrap: true,
          buildDefaultDragHandles: false,
          itemCount: order.length,
          onReorder: (from, to) => _move(order, from, from < to ? to - 1 : to),
          itemBuilder: (context, index) {
            final id = order[index];
            final (icon, english, simplified, traditional) = id == 'undo'
                ? (Icons.undo, 'Undo / redo', '撤销/重做', '復原/重做')
                : _toolbarItems[id]!;
            final ids = id == 'undo' ? const ['undo', 'redo'] : [id];
            final isHidden = ids.every(hidden.contains);
            final title = _label(context, english, simplified, traditional);
            return ListTile(
              key: ValueKey(id),
              minTileHeight: 44,
              horizontalTitleGap: 10,
              contentPadding: const EdgeInsetsDirectional.fromSTEB(18, 0, 8, 0),
              leading: Icon(icon, size: 19),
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
                      final updated = referenceHiddenToolbarActions;
                      if (isHidden) {
                        updated.removeAll(ids);
                      } else {
                        updated.addAll(ids);
                      }
                      stows.editorHiddenActions.value = updated.join(',');
                    },
                  ),
                  if (index >= _fixed.length)
                    CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(_settingsOrder(), index, index - 1),
                        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(_settingsOrder(), index, index + 1),
                      },
                      child: Focus(
                        child: Tooltip(
                          message: _label(context, 'Reorder $title', '调整$title顺序', '調整$title順序'),
                          child: ReorderableDragStartListener(
                            index: index,
                            child: const SizedBox.square(dimension: 40, child: Icon(Icons.drag_handle, size: 18)),
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 40),
                ],
              ),
            );
          },
        );
      },
  );
}
