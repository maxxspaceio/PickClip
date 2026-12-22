import 'package:material_ui/material_ui.dart';
import '../theme.dart';

/// Shared visual components reused across the four Stitch-aligned screens.
///
/// Styling follows `docs/stitch_ui/clipnote_design_system.md`: tonal surface
/// layering + 1px `outline-variant` hairlines instead of heavy shadows;
/// compact 4/8/12/16 radius scale; 100ms color transitions.
export '../theme.dart';

/// Primary action button: cobalt fill, white label, 8px radius.
class AppPrimaryButton extends StatelessWidget {
  const AppPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.trailing,
  });

  final String label;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.onPrimary,
        disabledBackgroundColor: AppColors.surfaceContainer,
        disabledForegroundColor: AppColors.onSurfaceVariant,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        textStyle: AppTextStyles.labelMd,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18),
            const SizedBox(width: AppSpacing.xs),
          ],
          Text(label),
          if (trailing != null) ...[
            const SizedBox(width: AppSpacing.sm),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Secondary / outlined button: lowest surface, hairline border.
class AppSecondaryButton extends StatelessWidget {
  const AppSecondaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.onSurface,
        side: const BorderSide(color: AppColors.outlineVariant),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        textStyle: AppTextStyles.labelMd,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18),
            const SizedBox(width: AppSpacing.xs),
          ],
          Text(label),
        ],
      ),
    );
  }
}

/// Icon-only toolbar button with the quiet surface-container hover state.
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    this.tooltip,
    this.onPressed,
    this.color,
  });

  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      color: color ?? AppColors.onSurfaceVariant,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        hoverColor: AppColors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    );
  }
}

/// Interactive clip card: lowest-surface fill, hairline border; selected
/// cards switch to the primary border color (Stitch `card-interactive-2`).
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.selected = false,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.lg - 2),
  });

  final Widget child;
  final bool selected;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceLowest,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(
          color: selected ? AppColors.primary : AppColors.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        hoverColor: AppColors.surfaceLow,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Compact source badge in the list card header (Stitch source chip).
class SourceBadge extends StatelessWidget {
  const SourceBadge({
    super.key,
    required this.label,
    this.icon,
    this.tertiary = false,
  });

  final String label;
  final IconData? icon;
  final bool tertiary;

  @override
  Widget build(BuildContext context) {
    final foreground = tertiary
        ? AppColors.tertiary
        : AppColors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs / 2,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: AppSpacing.xs),
          ],
          Text(
            label,
            style: AppTextStyles.labelSm.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}

/// Tag chip; [onRemove] renders a close affordance (Stitch `chip-input`).
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.label,
    this.onRemove,
    this.active = false,
  });

  final String label;
  final VoidCallback? onRemove;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final foreground = active ? AppColors.primary : AppColors.onSurfaceVariant;
    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.xs / 2,
        onRemove != null ? AppSpacing.xs : AppSpacing.sm,
        AppSpacing.xs / 2,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: active
            ? null
            : Border.all(color: AppColors.outlineVariant, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: AppTextStyles.labelSm.copyWith(color: foreground)),
          if (onRemove != null) ...[
            const SizedBox(width: AppSpacing.xs),
            GestureDetector(
              onTap: onRemove,
              child: const Icon(Icons.close, size: 14,
                  color: AppColors.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Filter pill for the search page source facets; active = primary fill.
class FilterPill extends StatelessWidget {
  const FilterPill({
    super.key,
    required this.label,
    this.active = false,
    this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppColors.primary : AppColors.surfaceLowest,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        side: BorderSide(
          color: active ? AppColors.primary : AppColors.outlineVariant,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs + 2,
          ),
          child: Text(
            label,
            style: AppTextStyles.labelMd.copyWith(
              color: active ? AppColors.onPrimary : AppColors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Left navigation rail entry (Stitch nav `a` items).
class RailNavItem extends StatelessWidget {
  const RailNavItem({
    super.key,
    required this.icon,
    required this.label,
    this.count,
    this.active = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String? count;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = active
        ? AppColors.primary
        : AppColors.onSurfaceVariant;
    return Material(
      color: active ? AppColors.surfaceLowest : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.md),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: active
            ? const BorderSide(color: AppColors.outlineVariant)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        hoverColor: AppColors.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  label,
                  style: AppTextStyles.labelMd.copyWith(color: foreground),
                ),
              ),
              if (count != null)
                Text(
                  count!,
                  style: AppTextStyles.monoSm
                      .copyWith(color: AppColors.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small muted section label inside the rail.
class RailSectionHeader extends StatelessWidget {
  const RailSectionHeader({super.key, required this.label, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: AppTextStyles.labelSm
                .copyWith(color: AppColors.onSurfaceVariant),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Success-tinted sync status badge used in the shared titlebar.
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    this.icon = Icons.cloud_done,
    this.success = true,
  });

  final String label;
  final IconData icon;
  final bool success;

  @override
  Widget build(BuildContext context) {
    final container = success
        ? AppColors.successContainer
        : AppColors.surfaceContainer;
    final foreground = success
        ? AppColors.onSuccessContainer
        : AppColors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs / 2,
      ),
      decoration: BoxDecoration(
        color: container,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: foreground),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: AppTextStyles.labelSm.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}
