import 'package:flutter/material.dart';

import '../theme.dart';
import '../../core/i18n.dart';

class TabItem {
  final IconData icon;
  final String label;
  final int badge;

  const TabItem(this.icon, this.label, {this.badge = 0});
}

/// The bottom tab bar, with a red number badge where needed.
class AppTabBar extends StatelessWidget {
  final List<TabItem> items;
  final int index;
  final ValueChanged<int> onTap;

  const AppTabBar({super.key, required this.items, required this.index, required this.onTap});

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          color: Color(0xF2F9F9F9),
          border: Border(top: BorderSide(color: AppColors.separator, width: 0.5)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onTap(i),
                      child: _Item(item: items[i], selected: i == index),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _Item extends StatelessWidget {
  final TabItem item;
  final bool selected;

  const _Item({required this.item, required this.selected});

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.accent : AppColors.grey;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(item.icon, color: color, size: 26),
            if (item.badge > 0)
              Positioned(
                right: -10,
                top: -4,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(color: AppColors.noGo, borderRadius: BorderRadius.circular(9)),
                  child: Text(
                    '${item.badge}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: 'Inter', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Text(t(item.label), style: AppText.caption.copyWith(color: color, fontSize: 11, fontWeight: FontWeight.w500)),
      ],
    );
  }
}
