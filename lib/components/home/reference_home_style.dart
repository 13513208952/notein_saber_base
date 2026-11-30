import 'package:material_ui/material_ui.dart';

String homeLabel(BuildContext context, String english, String chinese) =>
    Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;

const homeBackground = Color(0xff1e1e1e);
const homePanel = Color(0xff303030);
const homeMuted = Color(0xffaaaaaa);
const homeAccent = Color(0xff2989cf);
const homeDivider = Color(0x13ffffff);
const homePaper = Color(0xfffdfaf4);

const referencePaperColors = [
  ('Cream', '米黄色', Color(0xffffe8b8)),
  ('White', '白色', homePaper),
  ('Mist', '雾青', Color(0xffe8f0ee)),
  ('Gray', '浅灰', Color(0xffe8e4e5)),
  ('Dark', '深色', Color(0xff292929)),
];

class ReferencePaperSwatch extends StatelessWidget {
  const ReferencePaperSwatch(this.color, {super.key, required this.selected});

  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 20,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: selected ? const Color(0xff0785f4) : Colors.white24,
          width: selected ? 1.5 : 1,
        ),
      ),
    ),
  );
}

ThemeData referenceHomeTheme(BuildContext context) {
  final theme = Theme.of(context);
  return theme.copyWith(
    colorScheme: const ColorScheme.dark(
      primary: homeAccent,
      surface: homeBackground,
      onSurface: Color(0xffeeeeee),
    ),
    scaffoldBackgroundColor: homeBackground,
    canvasColor: homeBackground,
    dividerColor: homeDivider,
    textTheme: theme.textTheme.apply(
      bodyColor: const Color(0xffeeeeee),
      displayColor: const Color(0xffeeeeee),
    ),
    iconTheme: const IconThemeData(color: Color(0xffeeeeee), size: 23),
  );
}

const folderColors = [
  Color(0xfff5f4ef),
  Color(0xff4b4e61),
  Color(0xffe8b5a4),
  Color(0xffd68283),
  Color(0xff7897b9),
  Color(0xff90bdc2),
  Color(0xffefcb79),
  Color(0xffa59bbd),
  Color(0xff9cbdb2),
];

String folderColorLabel(BuildContext context, int index) => switch (index) {
  0 => homeLabel(context, 'White', '白色'),
  1 => homeLabel(context, 'Gray', '灰色'),
  2 => homeLabel(context, 'Peach', '桃色'),
  3 => homeLabel(context, 'Red', '红色'),
  4 => homeLabel(context, 'Blue', '蓝色'),
  5 => homeLabel(context, 'Cyan', '青色'),
  6 => homeLabel(context, 'Yellow', '黄色'),
  7 => homeLabel(context, 'Purple', '紫色'),
  8 => homeLabel(context, 'Green', '绿色'),
  _ => homeLabel(context, 'All colors', '全部颜色'),
};

class FolderPalette extends StatelessWidget {
  const FolderPalette({super.key, required this.selected, required this.onSelect});

  final int? selected;
  final ValueChanged<int?> onSelect;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Wrap(
      alignment: WrapAlignment.center,
      children: [
        for (var i = -1; i < folderColors.length; i++)
          Semantics(
            selected: (i < 0 ? null : i) == selected,
            child: IconButton(
              tooltip: folderColorLabel(context, i),
              constraints: const BoxConstraints(minWidth: 33, minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              onPressed: () => onSelect(i < 0 ? null : i),
              icon: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < 0 ? null : folderColors[i],
                  gradient: i < 0
                      ? const SweepGradient(colors: [
                          Color(0xff83abb0), Color(0xffd29ba2),
                          Color(0xffe6c778), Color(0xff83abb0),
                        ])
                      : null,
                  border: (i < 0 ? null : i) == selected
                      ? Border.all(color: Colors.white, width: 2)
                      : null,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class HomeEmptyState extends StatelessWidget {
  const HomeEmptyState({super.key, required this.filtered, this.bottomInset = 0});

  final bool filtered;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width <= 660;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          (constraints.maxHeight + bottomInset - size.height * .5715).clamp(12.0, double.infinity),
          18,
          100,
        ),
        child: Semantics(
          liveRegion: true,
          child: Column(
            children: [
              CustomPaint(
                size: compact ? const Size(180, 111) : const Size(230, 142),
                painter: const _EmptyPaperPainter(),
              ),
              SizedBox(height: (size.height * .06).clamp(18.0, 69.0).toDouble()),
              Text(
                filtered
                    ? homeLabel(context, 'No matching items', '没有匹配的项目')
                    : homeLabel(context, 'No notes yet', '暂无笔记'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: homeAccent, fontSize: 17, fontWeight: FontWeight.w600),
              ),
              if (!filtered)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    homeLabel(context, 'Tap “+” to create or import a document', '点击右下角“+”号创建更多格式文档'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: homeAccent, fontSize: 17),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyPaperPainter extends CustomPainter {
  const _EmptyPaperPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 230, size.height / 142);
    final paint = Paint()..strokeCap = StrokeCap.round;
    paint
      ..color = const Color(0xff203343)
      ..strokeWidth = 18;
    for (final (x, y, end) in const [(39.0, 51.0, 112.0), (169.0, 32.0, 221.0), (19.0, 89.0, 79.0), (192.0, 70.0, 199.0), (218.0, 70.0, 223.0), (85.0, 108.0, 181.0)]) {
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
    }
    final border = Paint()
      ..color = const Color(0xff235b8c)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.save();
    canvas.translate(115, 80);
    canvas.rotate(-.122);
    final back = RRect.fromRectAndRadius(const Rect.fromLTWH(-46, -55, 92, 109), const Radius.circular(4));
    canvas.drawRRect(back, paint..color = const Color(0xff27303a));
    canvas.drawRRect(back, border);
    canvas.restore();
    final front = Path()
      ..moveTo(95, 3)
      ..lineTo(157, 3)
      ..lineTo(178, 23)
      ..lineTo(178, 111)
      ..quadraticBezierTo(178, 115, 174, 115)
      ..lineTo(95, 115)
      ..quadraticBezierTo(91, 115, 91, 111)
      ..lineTo(91, 7)
      ..quadraticBezierTo(91, 3, 95, 3)
      ..close();
    canvas.drawPath(front, paint..color = const Color(0xff293039));
    canvas.drawPath(front, border);
    canvas.drawPath(Path()..moveTo(157, 4)..lineTo(157, 24)..lineTo(177, 24), border);
    for (final y in const [25.0, 42.0, 60.0, 78.0, 96.0]) {
      canvas.drawLine(Offset(105, y), Offset(y == 25 || y == 96 ? 141 : 165, y), border);
    }
  }

  @override
  bool shouldRepaint(_EmptyPaperPainter oldDelegate) => false;
}

RelativeRect homePopupPosition(BuildContext anchorContext) {
  final overlay = Navigator.of(anchorContext).overlay!.context.findRenderObject()! as RenderBox;
  final anchor = anchorContext.findRenderObject()! as RenderBox;
  final point = anchor.localToGlobal(Offset(0, anchor.size.height), ancestor: overlay);
  return RelativeRect.fromSize(point & Size(anchor.size.width, 0), overlay.size);
}
