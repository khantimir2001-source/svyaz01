import 'package:flutter/material.dart';
import '../../core/palette.dart';
import 'neu_container.dart';

class NeuNavItem {
  const NeuNavItem(this.icon, this.label);
  final IconData icon;
  final String label;
}

class NeuBottomBar extends StatelessWidget {
  const NeuBottomBar({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onChanged,
  });

  final List<NeuNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onChanged;

  static const defaultItems = [
    NeuNavItem(Icons.forum_rounded, 'Чаты'),
    NeuNavItem(Icons.call_rounded, 'Звонки'),
    NeuNavItem(Icons.extension_rounded, 'Модули'),
    NeuNavItem(Icons.person_rounded, 'Профиль'),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 5, 16, 10),
        child: NeuContainer(
          radius: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == currentIndex,
                    label: items[i].label,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        height: 48,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i == currentIndex
                              ? Pal.c(0xFF351522)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(22),
                          border: i == currentIndex
                              ? Border.all(color: Pal.c(0xFF542238))
                              : null,
                        ),
                        child: Icon(
                          items[i].icon,
                          color: i == currentIndex
                              ? Pal.c(0xFFE07A9B)
                              : Pal.c(0xFF96939D),
                          size: 23,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
