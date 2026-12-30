part of 'design.dart';

class GlassSpinner extends StatelessWidget {
  const GlassSpinner({super.key});
  @override
  Widget build(BuildContext context) => nativeGlass
      ? const ng.LiquidGlassActivityIndicator(color: snow, size: 26)
      : const CupertinoActivityIndicator(color: snow);
}

class GlassToggle extends StatelessWidget {
  const GlassToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeTrackColor = cyan,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeTrackColor;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 56,
    height: 48,
    child: Center(
      child: nativeGlass
          ? ng.LiquidGlassToggle(
              value: value,
              enabled: onChanged != null,
              color: activeTrackColor,
              onChanged: (v) => onChanged?.call(v),
            )
          : CupertinoSwitch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: activeTrackColor,
            ),
    ),
  );
}

class GlassSlider extends StatelessWidget {
  const GlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
  });
  final double value, min, max;
  final ValueChanged<double>? onChanged;
  @override
  Widget build(BuildContext context) => nativeGlass
      ? ng.LiquidGlassSlider(
          value: value,
          min: min,
          max: max,
          enabled: onChanged != null,
          onChanged: (v) => onChanged?.call(v),
          color: cyan,
        )
      : CupertinoSlider(
          value: value,
          min: min,
          max: max,
          onChanged: onChanged,
          activeColor: cyan,
        );
}

class GlassSegments<T extends Object> extends StatelessWidget {
  const GlassSegments({
    super.key,
    required this.groupValue,
    required this.children,
    required this.onValueChanged,
  });
  final T groupValue;
  final Map<T, Text> children;
  final ValueChanged<T?> onValueChanged;
  @override
  Widget build(BuildContext context) {
    final keys = children.keys.toList();
    final scale = MediaQuery.textScalerOf(context).scale(15);
    if (nativeGlass && scale <= 19) {
      return ng.LiquidGlassSegmentedControl(
        labels: [for (final text in children.values) text.data!],
        selectedIndex: keys.indexOf(groupValue).clamp(0, keys.length - 1),
        height: 44,
        onValueChanged: (index) {
          if (index >= 0 && index < keys.length) onValueChanged(keys[index]);
        },
      );
    }
    if (scale > 19 || MediaQuery.sizeOf(context).width < 335) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final e in children.entries)
            Semantics(
              selected: e.key == groupValue,
              child: Pill(
                label: e.value.data!,
                primary: e.key == groupValue,
                onPressed: () => onValueChanged(e.key),
              ),
            ),
        ],
      );
    }
    if (!MediaQuery.disableAnimationsOf(context)) {
      return lg.GlassSegmentedControl(
        segments: [
          for (final value in children.values)
            lg.GlassSegment(label: value.data!),
        ],
        selectedIndex: keys.indexOf(groupValue).clamp(0, keys.length - 1),
        onSegmentSelected: (i) => onValueChanged(keys[i]),
        height: 44,
        selectedTextStyle: bodyText.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        unselectedTextStyle: caption.copyWith(fontSize: 14),
        indicatorColor: const Color(0x44bceaff),
      );
    }
    return Glass(
      blur: 0,
      radius: 24,
      padding: const EdgeInsets.all(3),
      shadow: false,
      tint: const Color(0x11000000),
      child: CupertinoSlidingSegmentedControl<T>(
        groupValue: groupValue,
        children: {
          for (final e in children.entries)
            e.key: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                e.value.data!,
                textAlign: TextAlign.center,
                style: bodyText.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: groupValue == e.key ? snow : dim,
                ),
              ),
            ),
        },
        backgroundColor: const Color(0x00000000),
        thumbColor: const Color(0x554A9EC6),
        onValueChanged: onValueChanged,
      ),
    );
  }
}

class GlassProgress extends StatelessWidget {
  const GlassProgress(this.value, {super.key});
  final double value;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Progress',
    value: '${(100 * value).round()}%',
    child: nativeGlass
        ? ng.LiquidGlassProgressView(
            progress: value,
            height: 6,
            progressTintColor: cyan,
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: ColoredBox(
              color: edge,
              child: Align(
                alignment: Alignment.centerLeft,
                child: AnimatedFractionallySizedBox(
                  widthFactor: value,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  child: const ColoredBox(
                    color: cyan,
                    child: SizedBox(height: 5),
                  ),
                ),
              ),
            ),
          ),
  );
}

class GlassPage extends StatelessWidget {
  const GlassPage({
    super.key,
    this.title,
    required this.child,
    this.trailing,
    this.busy = false,
  });
  final String? title;
  final Widget child;
  final Widget? trailing;
  final bool busy;
  @override
  Widget build(BuildContext context) {
    final label = title;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return CupertinoPageScaffold(
      backgroundColor: ink,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const AnimatedBackdrop(loop: false),
          const ColoredBox(color: Color(0x54000010)),
          SafeArea(
            child: Column(
              children: [
                if (label != null)
                  if (nativeGlass && !busy && trailing == null)
                    ng.LiquidGlassNavigationBar(
                      title: label,
                      brightness: Brightness.dark,
                      tintColor: snow,
                      height: 58,
                      leadingItems: const [
                        ng.LiquidGlassNavBarItem(
                          id: 'back',
                          icon: ng.NativeLiquidGlassIcon.sfSymbol(
                            'chevron.left',
                          ),
                        ),
                      ],
                      onItemTapped: (_) => Navigator.maybePop(context),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                      child: Row(
                        children: [
                          Glass(
                            radius: 26,
                            blur: 16,
                            child: Press(
                              label: 'Back',
                              onTap: busy
                                  ? null
                                  : () => Navigator.maybePop(context),
                              child: const Icon(
                                CupertinoIcons.chevron_left,
                                color: snow,
                                size: 20,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: subhead,
                            ),
                          ),
                          if (busy) const GlassSpinner() else ?trailing,
                        ],
                      ),
                    ),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: label == null || bottom > 0
                            ? double.infinity
                            : 760,
                      ),
                      child: child,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class FeatureHeading extends StatelessWidget {
  const FeatureHeading(this.icon, this.title, this.detail, {super.key});
  final IconData icon;
  final String title, detail;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Row(
      children: [
        Glass(
          radius: 22,
          blur: 14,
          padding: const EdgeInsets.all(15),
          child: Icon(icon, color: snow, size: 25),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: heading.copyWith(fontSize: 28)),
              const SizedBox(height: 4),
              Text(detail, style: caption),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Action IDs are local, never constructed from private labels.
Future<String?> glassActions(
  BuildContext context,
  Map<String, String> entries, {
  String? title,
  Set<String> danger = const {},
  String? current,
}) async {
  if (nativeGlass && !useHelpSheet) {
    final result = await ng.LiquidGlassAlert.show(
      context: context,
      title: title,
      style: ng.LiquidGlassAlertStyle.actionSheet,
      actions: [
        for (final e in entries.entries)
          ng.LiquidGlassAlertAction(
            id: e.key,
            title: e.value,
            isDestructive: danger.contains(e.key),
            icon: current == e.key
                ? const ng.NativeLiquidGlassIcon.sfSymbol('checkmark')
                : null,
          ),
        const ng.LiquidGlassAlertAction(
          id: '__dismiss',
          title: 'Cancel',
          isCancel: true,
        ),
      ],
    );
    return entries.containsKey(result) ? result : null;
  }
  return showCupertinoModalPopup<String>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 550,
            maxHeight: MediaQuery.sizeOf(sheet).height * .72,
          ),
          child: Glass(
            radius: 30,
            blur: 28,
            tint: const Color(0xF2233049),
            child: ColoredBox(
              color: const Color(0xAD071228),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(14),
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 5,
                      decoration: BoxDecoration(
                        color: dim,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  if (title != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(
                        title,
                        style: subhead,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final e in entries.entries)
                    LineItem(
                      e.value,
                      destructive: danger.contains(e.key),
                      onTap: () => Navigator.pop(sheet, e.key),
                      trailing: current == e.key
                          ? const Icon(CupertinoIcons.checkmark, color: cyan)
                          : const SizedBox.shrink(),
                    ),
                  const SizedBox(height: 8),
                  Pill(
                    label: 'Cancel',
                    primary: false,
                    onPressed: () => Navigator.pop(sheet),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

// Sheet and Alert in 0.3.2 share one channel and install competing handlers.
// Keep one presenter per process. Use a text-only sheet on compact screens.
final bool useHelpSheet =
    nativeGlass &&
    WidgetsBinding
                .instance
                .platformDispatcher
                .views
                .first
                .physicalSize
                .shortestSide /
            WidgetsBinding
                .instance
                .platformDispatcher
                .views
                .first
                .devicePixelRatio <
        600;

void roomHelp(BuildContext context) {
  const title = 'Who can join?';
  const message =
      'Private rooms require an invitation. Share the ID of an unlisted room only with people you trust. Public rooms appear in Explore.';
  if (useHelpSheet) {
    ng.LiquidGlassSheet.show(context: context, title: title, message: message);
    return;
  }
  // The package popover in 0.3.2 never forwards its builder to UIKit.
  // Keep help readable on tablets with an anchored, populated Flutter popup.
  final box = context.findRenderObject() as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final screen = MediaQuery.sizeOf(context);
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheet) => Stack(
      children: [
        Positioned(
          right: (screen.width - rect.right).clamp(
            16.0,
            math.max(16.0, screen.width - 340),
          ),
          top: rect.bottom.clamp(38.0, math.max(38.0, screen.height - 320)),
          width: math.min(322.0, screen.width - 32),
          child: Glass(
            blur: 28,
            tint: const Color(0xEE182E49),
            child: ColoredBox(
              color: const Color(0xDF0C1831),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: screen.height * .68),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(title, style: subhead),
                      const SizedBox(height: 12),
                      const Text(message, style: bodyText),
                      const SizedBox(height: 16),
                      Pill(
                        label: 'Got it',
                        onPressed: () => Navigator.pop(sheet),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
