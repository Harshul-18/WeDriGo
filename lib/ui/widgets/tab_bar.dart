import 'package:flutter/material.dart';

import '../theme.dart';

class TabItem {
  /// Outline icon, shown when the tab is not selected.
  final IconData icon;

  /// Filled icon, shown when the tab is selected.
  final IconData selectedIcon;
  final String label;
  final int badge;

  const TabItem(this.icon, this.selectedIcon, this.label, {this.badge = 0});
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
          // Light grey bar, like Signal's, so it reads apart from the white page.
          color: AppColors.tabBar,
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
    // Selected: black and filled. Not selected: grey outline.
    final color = selected ? AppColors.text : AppColors.secondary;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(selected ? item.selectedIcon : item.icon, color: color, size: 26),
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
        Text(
          item.label,
          // One line: four tabs on a narrow phone must not overflow.
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.caption.copyWith(
            color: color,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
