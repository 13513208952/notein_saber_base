import 'package:material_ui/material_ui.dart';

const editorPageOverviewDuration = Duration(milliseconds: 240);
const editorPanelMotionCurve = Cubic(.2, .72, .2, 1);

extension EditorPanelTheme on BuildContext {
  bool get _darkPanel => Theme.brightnessOf(this) == Brightness.dark;

  Color get editorPanelBackground =>
      _darkPanel ? const Color(0xff202020) : const Color(0xfff1f1ef);
  Color get editorPanelInput =>
      _darkPanel ? const Color(0xff2a2a2a) : const Color(0xffe4e4e2);
  Color get editorPanelSelected =>
      _darkPanel ? const Color(0xff172f48) : const Color(0xffc8e1fc);
  Color get editorPanelAccent =>
      _darkPanel ? const Color(0xff57ddd0) : const Color(0xff007a72);

  String panelText(String english, String chinese) =>
      Localizations.localeOf(this).languageCode == 'zh' ? chinese : english;
}

class EditorPanelSearch extends StatelessWidget {
  const EditorPanelSearch({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    child: Semantics(
      label: label,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          hintText: label,
          prefixIcon: const Icon(Icons.search, size: 17),
          prefixIconConstraints: const BoxConstraints(minWidth: 35, minHeight: 32),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          isDense: true,
          filled: true,
          fillColor: context.editorPanelInput,
          border: OutlineInputBorder(
            borderSide: BorderSide.none,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    ),
  );
}

class EditorPanelEmpty extends StatelessWidget {
  const EditorPanelEmpty(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: ColorScheme.of(context).onSurfaceVariant),
      ),
    ),
  );
}

double editorPanelWidth(double availableWidth) => availableWidth <= 720
    ? (availableWidth * .72).clamp(0.0, 272.0)
    : (availableWidth * .1735).clamp(192.0, 272.0);
