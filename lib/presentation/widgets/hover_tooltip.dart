import 'common/blur_surface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../l10n/app_localizations.dart';
import '../../core/cpk_standards.dart';
import '../providers/simulation_session_provider.dart';
import '../providers/ui_state_provider.dart';
import '../screens/logic_lab/logic_lab_context.dart';

/// The consolidated information overlay for the entire app.
/// Handles both temporary hovers and pinned inspection states with crystal clear contrast.
class HoverTooltip extends ConsumerWidget {
  const HoverTooltip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final info = ref.watch(uIStateProvider);
    if (info == null) return const SizedBox.shrink();

    final isPinned = info.isPinned;
    final Color accentColor = info.accentColor ??
        (info.elementSymbol != null
            ? CPKStandards.getColor(info.elementSymbol!)
            : theme.colorScheme.primary);

    final screenWidth = MediaQuery.of(context).size.width;
    final isCompact = screenWidth < 700;
    final maxAllowedWidth = screenWidth - (isCompact ? 24 : 32);
    final targetWidth = isCompact
        ? maxAllowedWidth
        : (isPinned ? 320.0 : 270.0);
    final effectiveMaxWidth = targetWidth > maxAllowedWidth ? maxAllowedWidth : targetWidth;

    return Material(
      color: Colors.transparent,
      child: Container(
        padding: EdgeInsets.all(isCompact ? 12 : 16),
        constraints: BoxConstraints(maxWidth: effectiveMaxWidth),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A).withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: accentColor.withValues(alpha: isPinned ? 0.9 : 0.6),
            width: isPinned ? 2.0 : 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: accentColor.withValues(alpha: isPinned ? 0.35 : 0.2),
              blurRadius: 20,
              spreadRadius: 2,
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 15,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: BlurSurface(
            sigma: 16,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                _buildHeader(context, ref, info, theme, l10n, accentColor),
                const SizedBox(height: 10),
                Text(
                  info.description,
                  style: const TextStyle(
                    color: Color(0xFFF1F5F9),
                    fontSize: 12.5,
                    height: 1.45,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                if (info.formula != null) ...[
                  const SizedBox(height: 10),
                  _buildScientificContext(info.formula!, accentColor),
                ],
                if (info.stats != null && info.stats!.isNotEmpty) ...[
                  Divider(
                    color: Colors.white.withValues(alpha: 0.15),
                    height: 20,
                  ),
                  ...info.stats!.entries.map(
                    (e) => _buildStatRow(e.key, e.value, accentColor),
                  ),
                ],
                if (info.legends != null && info.legends!.isNotEmpty) ...[
                  Divider(
                    color: Colors.white.withValues(alpha: 0.15),
                    height: 20,
                  ),
                  _buildLegendSection(context, info.legends!, l10n),
                ],
                if (isPinned) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => openLogicLabForInfo(context, ref, info),
                      icon: const Icon(Icons.science_outlined, size: 16),
                      label: Text(
                        l10n?.openLogicLab ?? 'Open Logic Lab',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accentColor,
                        side: BorderSide(
                          color: accentColor.withValues(alpha: 0.6),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    WidgetRef ref,
    HoverInfo info,
    ThemeData theme,
    AppLocalizations? l10n,
    Color accentColor,
  ) {
    final badgeText = info.isPinned
        ? (l10n?.inspectionBadge ?? 'INSPECTION')
        : (l10n?.previewBadge ?? 'PREVIEW');

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (info.elementSymbol != null) ...[
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: accentColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                      child: Center(
                        child: Text(
                          info.elementSymbol!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      info.title.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        letterSpacing: 1.0,
                        fontFamily: 'monospace',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (info.isPinned) ...[
          Tooltip(
            message: l10n?.pausedStatus ?? 'Paused',
            child: Icon(
              Icons.pause_circle_outline_rounded,
              size: 17,
              color: accentColor.withValues(alpha: 0.9),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            padding: EdgeInsets.zero,
            // Keep a real touch target on phones; this is the only way to
            // release a pinned inspection and resume the canvas.
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            color: Colors.white70,
            tooltip: AppLocalizations.of(context)?.closeAction ?? 'Close',
            onPressed: () {
              // Close the whole inspection, not just the Flutter card, so the
              // canvas highlight and HUD selection cannot outlive the info.
              ref.read(uIStateProvider.notifier).setHoverInfo(null);
              ref.read(simulationSessionProvider.notifier).selectLayer(null);
              ref.read(simulationSessionProvider.notifier).selectInspector(null);
              ref.read(simulationSessionProvider.notifier).selectElement(null);
            },
          ),
        ],
      ],
    );
  }

  Widget _buildStatRow(String label, String value, Color accentColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScientificContext(String formula, Color accentColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accentColor.withValues(alpha: 0.3)),
      ),
      child: Text(
        formula,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontStyle: FontStyle.italic,
          fontFamily: 'serif',
        ),
      ),
    );
  }

  Widget _buildLegendSection(
    BuildContext context,
    List<LegendItem> legends,
    AppLocalizations? l10n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n?.visualKey.toUpperCase() ?? 'MERKKIEN SELITYS',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: legends
              .map(
                (item) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(item.icon, size: 13, color: item.color),
                    const SizedBox(width: 5),
                    Text(
                      item.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}
