import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/i18n/strings.g.dart';

class CanvasHud extends HookWidget {
  const new({
    super.key,
    required this.transformationController,
    required this.zoomLock,
    required this.setZoomLock,
    required this.resetZoom,
    required this.singleFingerPanLock,
    required this.setSingleFingerPanLock,
    required this.axisAlignedPanLock,
    required this.setAxisAlignedPanLock,
  });

  final TransformationController transformationController;
  final bool zoomLock;
  final ValueChanged<bool> setZoomLock;
  final VoidCallback? resetZoom;
  final bool singleFingerPanLock;
  final ValueChanged<bool> setSingleFingerPanLock;
  final bool axisAlignedPanLock;
  final ValueChanged<bool> setAxisAlignedPanLock;

  @override
  Widget build(BuildContext context) {
    /// The opacity of the HUD
    final opacity = useState(0.0);

    /// A timer to set the opacity to 0 after inactivity
    final hideTimer = useRef<Timer?>(null);
    useEffect(
      () =>
          () => hideTimer.value?.cancel(),
      const [],
    );

    void onTransform() {
      opacity.value = 1;
      hideTimer.value?.cancel();
      hideTimer.value = Timer(
        const Duration(seconds: 5),
        () => opacity.value = 0,
      );
    }

    useOnListenableChange(transformationController, onTransform);

    return IgnorePointer(
      ignoring: opacity.value < 0.5,
      child: AnimatedOpacity(
        opacity: opacity.value,
        duration: const Duration(milliseconds: 200),
        child: LayoutBuilder(
          builder: (context, bounds) => Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(
                top: (bounds.maxHeight * .21).clamp(50, 180),
              ),
              child: Material(
                color: const Color(0xf2292929),
                borderRadius: BorderRadius.circular(7),
                child: IconTheme(
                  data: const IconThemeData(color: Colors.white, size: 17),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedBuilder(
                        animation: transformationController,
                        builder: (context, _) => TextButton(
                          onPressed: resetZoom,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            minimumSize: const Size(52, 36),
                            foregroundColor: Colors.white,
                            disabledForegroundColor: Colors.white70,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            '${(transformationController.value.approxScale * 100).round()}%',
                          ),
                        ),
                      ),
                      SizedBox.square(
                        dimension: 36,
                        child: IconButton(
                          onPressed: () => setZoomLock(!zoomLock),
                          tooltip: zoomLock
                              ? t.editor.hud.unlockZoom
                              : t.editor.hud.lockZoom,
                          isSelected: zoomLock,
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            zoomLock ? Icons.lock_outline : Icons.lock_open,
                          ),
                        ),
                      ),
                      SizedBox.square(
                        dimension: 36,
                        child: PopupMenuButton<bool>(
                          tooltip: MaterialLocalizations.of(context)
                              .showMenuTooltip,
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.arrow_drop_down),
                          itemBuilder: (context) => [
                            CheckedPopupMenuItem(
                              value: false,
                              checked: singleFingerPanLock,
                              child: Text(t.editor.hud.lockSingleFingerPan),
                            ),
                            CheckedPopupMenuItem(
                              value: true,
                              checked: axisAlignedPanLock,
                              child: Text(t.editor.hud.lockAxisAlignedPan),
                            ),
                          ],
                          onSelected: (axis) {
                            if (axis) {
                              setAxisAlignedPanLock(!axisAlignedPanLock);
                            } else {
                              setSingleFingerPanLock(!singleFingerPanLock);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
