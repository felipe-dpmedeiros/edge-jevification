import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'motion.dart';
import 'adaptive_lists.dart';
import 'app_design.dart';
import 'glass.dart';

/// Asks the user to confirm an action. Resolves to `true` only on confirm.
Future<bool> showAppConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = false,
}) async {
  final design = AppDesign.of(context);
  if (design.isGlass) {
    final result = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(title),
        content: message == null ? null : Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(cancelLabel),
          ),
          CupertinoDialogAction(
            isDefaultAction: !destructive,
            isDestructiveAction: destructive,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  final result = await showDialog<bool>(
    context: context,
    animationStyle: AppMotion.dialog,
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        title: Text(title),
        content: message == null ? null : Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Asks for one line of text, e.g. a document name. Resolves to the trimmed
/// text, or null when cancelled or left empty.
Future<String?> showAppTextInputDialog(
  BuildContext context, {
  required String title,
  String? message,
  String initialValue = '',
  String? hint,
  required String confirmLabel,
  required String cancelLabel,
}) async {
  final design = AppDesign.of(context);
  Widget builder(BuildContext dialogContext) => _TextInputDialog(
    glass: design.isGlass,
    title: title,
    message: message,
    initialValue: initialValue,
    hint: hint,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
  );
  final Future<String?> pending;
  if (design.isGlass) {
    pending = showCupertinoDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: builder,
    );
  } else {
    pending = showDialog<String>(
      context: context,
      animationStyle: AppMotion.dialog,
      builder: builder,
    );
  }
  final result = await pending;
  final trimmed = result?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.glass,
    required this.title,
    required this.message,
    required this.initialValue,
    required this.hint,
    required this.confirmLabel,
    required this.cancelLabel,
  });

  final bool glass;
  final String title;
  final String? message;
  final String initialValue;
  final String? hint;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initialValue.length,
        );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text);

  @override
  Widget build(BuildContext context) {
    if (widget.glass) {
      return CupertinoAlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.message != null) ...[
              Text(widget.message!),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 10),
            CupertinoTextField(
              controller: _controller,
              autofocus: true,
              placeholder: widget.hint,
              clearButtonMode: OverlayVisibilityMode.editing,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: Text(widget.cancelLabel),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: _submit,
            child: Text(widget.confirmLabel),
          ),
        ],
      );
    }
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.message != null) ...[
            Text(widget.message!),
            const SizedBox(height: 16),
          ],
          TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(hintText: widget.hint),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// Presents [builder] as a modal sheet: a floating glass panel on Apple, a
/// Material 3 bottom sheet elsewhere.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
}) {
  final design = AppDesign.of(context);
  if (design.isGlass) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      barrierColor: Colors.black.withValues(alpha: design.isDark ? 0.42 : 0.22),
      sheetAnimationStyle: AppMotion.sheet,
      builder: (sheetContext) => _GlassSheetFrame(child: builder(sheetContext)),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    showDragHandle: true,
    sheetAnimationStyle: AppMotion.sheet,
    builder: (sheetContext) =>
        SafeArea(top: false, child: builder(sheetContext)),
  );
}

class _GlassSheetFrame extends StatelessWidget {
  const _GlassSheetFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final dark = design.isDark;
    final radius = BorderRadius.circular(design.sheetRadius);
    final fill = dark ? const Color(0xFF1C1C1E) : const Color(0xFFF7F7FA);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    Widget panel = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: fill.withValues(alpha: design.blurEnabled ? 0.84 : 0.98),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.12 : 0.6),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 5,
              decoration: BoxDecoration(
                color: (dark ? Colors.white : Colors.black).withValues(
                  alpha: 0.18,
                ),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 6),
            Flexible(child: child),
          ],
        ),
      ),
    );
    if (design.blurEnabled) {
      panel = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
        child: panel,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, bottomInset > 0 ? 6 : 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 40,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: radius, child: panel),
      ),
    );
  }
}

/// Title block for sheets.
class AppSheetHeader extends StatelessWidget {
  const AppSheetHeader({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 16),
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: design.isGlass
                ? TextStyle(
                    color: design.label,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  )
                : theme.textTheme.titleLarge,
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: design.isGlass
                  ? TextStyle(
                      color: design.secondaryLabel,
                      fontSize: 13.5,
                      height: 1.35,
                    )
                  : theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One choice of [showAppOptionsSheet].
class AppOption<T> {
  const AppOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
}

/// Lets the user pick one of [options]; resolves to the chosen value.
Future<T?> showAppOptionsSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<AppOption<T>> options,
  required bool Function(T value) isSelected,
}) {
  return showAppSheet<T>(
    context,
    builder: (sheetContext) => SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSheetHeader(title: title, subtitle: subtitle),
          AppListSection(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              for (final option in options)
                AppListTile(
                  title: option.label,
                  subtitle: option.subtitle,
                  icon: option.icon,
                  selected: isSelected(option.value),
                  showChevron: false,
                  onTap: () => Navigator.pop(sheetContext, option.value),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Short, non-blocking message at the bottom of the screen.
void showAppSnackBar(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  bool error = false,
  Duration duration = const Duration(seconds: 4),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final design = AppDesign.of(context);
  final scheme = Theme.of(context).colorScheme;
  messenger.hideCurrentSnackBar();

  if (design.isGlass) {
    final foreground = design.isDark ? Colors.white : design.label;
    messenger.showSnackBar(
      SnackBar(
        duration: duration,
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.transparent,
        elevation: 0,
        padding: EdgeInsets.zero,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        content: GlassSurface(
          borderRadius: BorderRadius.circular(22),
          padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              children: [
                if (error) ...[
                  Icon(
                    CupertinoIcons.exclamationmark_circle_fill,
                    color: design.destructive,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                if (actionLabel != null && onAction != null)
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(40, 36),
                    onPressed: () {
                      messenger.hideCurrentSnackBar();
                      onAction();
                    },
                    child: Text(
                      actionLabel,
                      style: TextStyle(
                        color: design.accent,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    );
    return;
  }

  messenger.showSnackBar(
    SnackBar(
      duration: duration,
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? scheme.errorContainer : null,
      content: Text(
        message,
        style: error ? TextStyle(color: scheme.onErrorContainer) : null,
      ),
      action: actionLabel == null || onAction == null
          ? null
          : SnackBarAction(
              label: actionLabel,
              textColor: error ? scheme.onErrorContainer : null,
              onPressed: onAction,
            ),
    ),
  );
}
