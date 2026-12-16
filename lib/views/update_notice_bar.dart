import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A downloaded update waits to be installed, and this says so until it is.
class UpdateNoticeBar extends ConsumerWidget {
  const UpdateNoticeBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateStateProvider);
    if (state is! UpdateReady) {
      return const SizedBox.shrink();
    }
    final appLocalizations = context.appLocalizations;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.listInsets.margin,
        0,
        context.listInsets.margin,
        8,
      ),
      child: Card(
        radius: AppCorner.xl,
        onPressed: () {
          unawaited(ref.read(updateActionProvider.notifier).install());
        },
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
          child: Row(
            spacing: 12,
            children: [
              GlyphIcon(
                AppGlyphs.cloudDownload,
                size: 20,
                color: context.colorScheme.primary,
              ),
              Expanded(
                child: Text(
                  appLocalizations.updateBarTip(state.tag),
                  style: AppTextStyle.subheadline.of(context),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const GlyphIcon(AppGlyphs.chevronForward, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
