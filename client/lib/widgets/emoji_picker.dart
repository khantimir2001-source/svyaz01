import 'package:flutter/material.dart';
import '../core/palette.dart';

const svyazEmojiCodes = <String>[
  's1_01',
  's1_02',
  's1_03',
  's1_04',
  's1_05',
  's1_06',
  's1_07',
  's1_08',
  's1_09',
  's1_10',
  's1_11',
  's1_12',
  's1_13',
  's1_14',
  's1_15',
  's1_16',
  's1_17',
  's1_18',
  's1_19',
  's1_20',
  's1_21',
  's1_22',
  's1_23',
  's1_24',
  's1_25',
  's1_26',
  's1_27',
  's1_28',
  's1_29',
  's1_30',
  's1_31',
  's1_32',
  's1_33',
  's1_34',
  's1_35',
  's1_36',
  's1_37',
  's1_38',
  's1_39',
  's1_40',
  's1_41',
  's1_42',
  's1_43',
  's1_44',
  's1_45',
  's1_46',
  's1_47',
  's1_48',
  's1_49',
  's1_50',
  's1_51',
  's1_52',
  's1_53',
  's1_54',
  's1_55',
  's1_56',
  's1_57',
  's2_01',
  's2_02',
  's2_03',
  's2_04',
  's2_05',
  's2_06',
  's2_07',
  's2_08',
  's2_09',
  's2_10',
  's2_11',
  's2_12',
  's2_13',
  's2_14',
  's2_15',
  's2_16',
  's2_17',
  's2_18',
  's2_19',
  's2_20',
  's2_21',
  's2_22',
  's2_23',
  's2_24',
  's2_25',
  's2_26',
  's2_27',
  's2_28',
  's2_29',
  's2_30',
  's2_31',
  's3_01',
  's3_02',
  's3_03',
  's3_04',
  's3_05',
  's3_06',
  's3_07',
  's3_08',
  's3_09',
  's3_10',
  's3_11',
  's3_12',
  's3_13',
  's3_14',
  's3_15',
  's3_16',
  's3_17',
  's3_18',
  's3_19',
  's3_20',
  's3_21',
  's3_22',
  's3_23',
  's3_24',
  's3_25',
  's3_26',
  's3_27',
  's3_28',
  's3_29',
  's3_30',
  's3_31',
  's3_32',
  's4_01',
  's4_02',
  's4_03',
  's4_04',
  's4_05',
  's4_06',
  's4_07',
  's4_08',
  's4_09',
  's4_10',
  's4_11',
  's4_12',
  's4_13',
  's4_14',
  's4_15',
  's4_16',
  's4_17',
  's4_18',
  's4_19',
  's4_20',
  's4_21',
  's4_22',
  's4_23',
  's4_24',
  's4_25',
  's4_26',
  's4_27',
  's4_28',
  's4_29',
  's4_30',
  's5_01',
  's5_02',
  's5_03',
  's5_04',
  's5_05',
  's5_06',
  's5_07',
  's5_08',
  's5_09',
  's5_10',
  's5_11',
  's5_12',
  's5_13',
  's5_14',
  's5_15',
  's5_16',
  's5_17',
  's5_18',
  's5_19',
  's5_20',
  's5_21',
  's5_22',
  's5_23',
  's5_24',
  's5_25',
  's5_26',
  's5_27',
  's5_28',
  's5_29',
  's5_30',
  's5_31',
  's5_32',
  's5_33',
  's5_34',
  's5_35',
  's5_36',
  's5_37',
  's5_38',
];

String svyazEmojiAsset(String code) => 'assets/emojis/$code.png';
bool isSvyazEmoji(String value) => svyazEmojiCodes.contains(value);

class SvyazEmojiPicker extends StatefulWidget {
  const SvyazEmojiPicker({
    super.key,
    required this.initialFavorites,
    required this.onFavoritesChanged,
  });

  final Set<String> initialFavorites;
  final ValueChanged<Set<String>> onFavoritesChanged;

  static Future<String?> show(
    BuildContext context, {
    required Set<String> favorites,
    required ValueChanged<Set<String>> onFavoritesChanged,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Pal.c(0xFF211820),
      builder: (_) => SvyazEmojiPicker(
        initialFavorites: favorites,
        onFavoritesChanged: onFavoritesChanged,
      ),
    );
  }

  @override
  State<SvyazEmojiPicker> createState() => _SvyazEmojiPickerState();
}

class _SvyazEmojiPickerState extends State<SvyazEmojiPicker> {
  late Set<String> _favorites;
  final _search = TextEditingController();
  String _category = 'all';

  @override
  void initState() {
    super.initState();
    _favorites = {...widget.initialFavorites};
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _filtered {
    Iterable<String> values = svyazEmojiCodes;
    if (_category == 'favorites') {
      values = values.where(_favorites.contains);
    } else if (_category != 'all') {
      values = values.where((e) => e.startsWith('${_category}_'));
    }
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty) values = values.where((e) => e.contains(q));
    return values.toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 14,
          right: 14,
          top: 14,
          bottom: MediaQuery.of(context).viewInsets.bottom + 14,
        ),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .68,
          child: Column(
            children: [
              Row(children: [
                const Expanded(
                  child: Text('Эмодзи свяzь',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                Text('${svyazEmojiCodes.length}'),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Поиск по коду, например s2_12',
                  isDense: true,
                  filled: true,
                  fillColor: Pal.c(0xFF151219),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  _tab('all', 'Все'),
                  _tab('favorites', 'Избранное'),
                  for (var i = 1; i <= 5; i++) _tab('s$i', 'Набор $i'),
                ]),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: items.isEmpty
                    ? const Center(child: Text('Ничего не найдено'))
                    : GridView.builder(
                        itemCount: items.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemBuilder: (context, index) {
                          final code = items[index];
                          return Stack(
                            children: [
                              Positioned.fill(
                                child: Material(
                                  color: Pal.c(0xFF30232E),
                                  borderRadius: BorderRadius.circular(12),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => Navigator.pop(context, code),
                                    child: Padding(
                                      padding: const EdgeInsets.all(5),
                                      child: Image.asset(svyazEmojiAsset(code)),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      if (!_favorites.add(code))
                                        _favorites.remove(code);
                                      widget
                                          .onFavoritesChanged({..._favorites});
                                    });
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      color: Pal.c(0xDD17131A),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      _favorites.contains(code)
                                          ? Icons.star
                                          : Icons.star_border,
                                      size: 14,
                                      color: Pal.c(0xFFE0A9BD),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(String value, String label) {
    final selected = _category == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _category = value),
        selectedColor: Pal.c(0xFF71334F),
        backgroundColor: Pal.c(0xFF30232E),
      ),
    );
  }
}
