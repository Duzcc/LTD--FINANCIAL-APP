import 'package:flutter/material.dart';
import 'package:finance_app/core/theme/app_colors.dart';
import 'package:finance_app/core/widgets/brand_logo.dart';

/// Bong bóng mở Trợ lý AI, kéo đi đâu cũng được, thả ra thì dính vào mép gần nhất.
class AiBubble extends StatefulWidget {
  const AiBubble({super.key, required this.onTap});
  final VoidCallback onTap;
  @override
  State<AiBubble> createState() => _AiBubbleState();
}

class _AiBubbleState extends State<AiBubble> {
  static const size = 52.0, margin = 12.0;
  Offset? pos;
  bool dragging = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final maxX = box.maxWidth - size - margin, maxY = box.maxHeight - size - margin;
        // mặc định nằm góc dưới bên phải, ngay trên thanh điều hướng
        Offset clamp(Offset? p) => Offset((p ?? Offset(maxX, maxY)).dx.clamp(margin, maxX),
            (p ?? Offset(maxX, maxY)).dy.clamp(margin, maxY));
        final at = clamp(pos);
        return Stack(children: [
          AnimatedPositioned(
              duration: dragging ? Duration.zero : const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              left: at.dx,
              top: at.dy,
              child: GestureDetector(
                  onPanStart: (_) => setState(() => dragging = true),
                  // đọc vị trí từ state, vì lúc thả tay có thể chưa kịp vẽ lại
                  onPanUpdate: (d) => setState(() => pos = clamp(pos) + d.delta),
                  onPanEnd: (_) => setState(() {
                        final now = clamp(pos);
                        dragging = false;
                        pos = Offset(now.dx + size / 2 < box.maxWidth / 2 ? margin : maxX, now.dy);
                      }),
                  child: Tooltip(
                      message: 'Trợ lý AI',
                      child: Material(
                          key: const ValueKey('ai-bubble'),
                          color: Colors.white,
                          elevation: dragging ? 10 : 6,
                          shadowColor: AppColors.primaryGreen.withValues(alpha: .5),
                          shape: const CircleBorder(side: BorderSide(color: AppColors.primaryGreen, width: 2)),
                          child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: widget.onTap,
                              child: const SizedBox.square(
                                  dimension: size, child: Center(child: BrandLogo.ai(size: 32))))))))
        ]);
      });
}
