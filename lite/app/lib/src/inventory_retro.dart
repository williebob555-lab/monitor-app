import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'desk/retro.dart';

/// Shared classic desktop controls for inventory windows and their dialogs.
class InventoryAppearance extends StatelessWidget {
  const InventoryAppearance({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = ThemeData.light();
    return Theme(
      data: base.copyWith(
        colorScheme: base.colorScheme.copyWith(
          primary: W.navy,
          secondary: W.navy,
          surface: W.face,
          surfaceContainer: W.face,
          surfaceContainerHighest: W.light,
          onSurface: W.dark,
          onSurfaceVariant: const Color(0xff393939),
          outlineVariant: W.shadow,
          tertiary: const Color(0xff725400),
        ),
        textTheme: TextTheme(
          bodyLarge: rs(size: 12),
          bodyMedium: rs(size: 11),
          bodySmall: rs(size: 10),
          titleLarge: rs(size: 13, bold: true),
          titleMedium: rs(size: 12, bold: true),
          titleSmall: rs(size: 11, bold: true),
          labelLarge: rs(size: 11),
          labelMedium: rs(size: 10),
          labelSmall: rs(size: 9),
        ),
        visualDensity: VisualDensity.compact,
        inputDecorationTheme: InputDecorationTheme(
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.fromLTRB(4, 5, 4, 5),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          labelStyle: rs(size: 10),
          hintStyle: rs(size: 10, color: const Color(0xff595959)),
        ),
        scrollbarTheme: const ScrollbarThemeData(
          radius: Radius.zero,
          thickness: WidgetStatePropertyAll(13),
          thumbColor: WidgetStatePropertyAll(W.shadow),
          trackColor: WidgetStatePropertyAll(W.light),
        ),
      ),
      child: DefaultTextStyle(style: rs(size: 11), child: child),
    );
  }
}

class InventoryButton extends StatelessWidget {
  const InventoryButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.down = false,
    this.primary = false,
    this.height = 27,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final bool down, primary;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onPressed != null,
    onTap: onPressed,
    child: Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      child: FocusableActionDetector(
        enabled: onPressed != null,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onPressed?.call();
              return null;
            },
          ),
        },
        child: RButton(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          onPressed: onPressed,
          down: down,
          child: DefaultTextStyle.merge(
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: rs(
              size: 10,
              bold: primary,
              color: onPressed == null ? const Color(0xff595959) : W.dark,
            ),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class InventoryTab extends StatelessWidget {
  const InventoryTab({
    super.key,
    required this.selected,
    required this.label,
    required this.onSelected,
  });
  final bool selected;
  final Widget label;
  final ValueChanged<bool> onSelected;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: InventoryButton(
      down: selected,
      primary: true,
      onPressed: () => onSelected(!selected),
      child: label,
    ),
  );
}

class InventoryCheck extends StatelessWidget {
  const InventoryCheck({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final Widget label;
  final bool selected;
  final ValueChanged<bool> onSelected;
  @override
  Widget build(BuildContext context) => Semantics(
    checked: selected,
    child: InventoryButton(
      onPressed: () => onSelected(!selected),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Bevelled(
            bevel: Bevel.sunken,
            fill: W.white,
            child: SizedBox(
              width: 9,
              height: 9,
              child: selected
                  ? const Icon(Icons.check, size: 9, color: W.dark)
                  : null,
            ),
          ),
          label,
        ],
      ),
    ),
  );
}

class InventoryTag extends StatelessWidget {
  const InventoryTag({super.key, required this.label, required this.onDeleted});
  final Widget label;
  final VoidCallback onDeleted;
  @override
  Widget build(BuildContext context) => Bevelled(
    bevel: Bevel.sunken,
    fill: W.light,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        Flexible(
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: DefaultTextStyle.merge(
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: label,
            ),
          ),
        ),
        Tooltip(
          message: 'Remove filter',
          child: InventoryButton(
            height: 21,
            onPressed: onDeleted,
            child: const Icon(Icons.close, size: 11, color: W.dark),
          ),
        ),
      ],
    ),
  );
}

class InventoryOption extends StatelessWidget {
  const InventoryOption({
    super.key,
    required this.label,
    required this.onPressed,
  });
  final Widget label;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) =>
      InventoryButton(onPressed: onPressed, child: label);
}

class InventoryInset extends StatelessWidget {
  const InventoryInset({super.key, required this.child, this.fill = W.white});
  final Widget child;
  final Color fill;
  @override
  Widget build(BuildContext context) => RField(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    fill: fill,
    child: child,
  );
}

class InventoryCombo<T> extends StatelessWidget {
  const InventoryCombo({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.dropdownKey,
  });
  final String label;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final Key? dropdownKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      RText(label, size: 10),
      const SizedBox(height: 2),
      InventoryInset(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            key: dropdownKey,
            value: value,
            items: items,
            onChanged: onChanged,
            isExpanded: true,
            isDense: true,
            dropdownColor: W.face,
            borderRadius: BorderRadius.zero,
            menuMaxHeight: 300,
            padding: const EdgeInsets.only(left: 3),
            style: rs(size: 11),
            icon: const Bevelled(
              child: Icon(Icons.arrow_drop_down, color: W.dark, size: 16),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Modal property sheets use the same frame and title strip as the desktop.
class InventoryDialog extends StatelessWidget {
  const InventoryDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
    this.scrollable = false,
    this.closable = true,
    this.alignment = Alignment.center,
    this.width = 520,
  });
  final Widget title, content;
  final List<Widget> actions;
  final bool scrollable, closable;
  final Alignment alignment;
  final double width;

  @override
  Widget build(BuildContext context) => InventoryAppearance(
    child: Dialog(
      alignment: alignment,
      constraints: BoxConstraints(maxWidth: width),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      insetPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 16),
      child: Bevelled(
        bevel: Bevel.window,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [W.navy, W.navyEnd]),
              ),
              child: SizedBox(
                height: 25,
                child: Row(
                  children: [
                    const SizedBox(width: 6),
                    Expanded(
                      child: DefaultTextStyle(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: rs(size: 12, bold: true, color: W.white),
                        child: title,
                      ),
                    ),
                    Tooltip(
                      message: 'Close window',
                      child: InventoryButton(
                        height: 21,
                        onPressed: closable
                            ? () => Navigator.pop(context)
                            : null,
                        child: const Icon(Icons.close, color: W.dark, size: 12),
                      ),
                    ),
                    const SizedBox(width: 2),
                  ],
                ),
              ),
            ),
            Flexible(
              child: scrollable
                  ? Scrollbar(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(10),
                        child: content,
                      ),
                    )
                  : Padding(padding: const EdgeInsets.all(10), child: content),
            ),
            if (actions.isNotEmpty) ...[
              const Groove(),
              Padding(
                padding: const EdgeInsets.all(7),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  runSpacing: 5,
                  spacing: 6,
                  children: actions,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
