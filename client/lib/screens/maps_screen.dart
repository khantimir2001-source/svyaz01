import 'dart:convert';

import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../storage/local_database.dart';

class MapsScreen extends StatefulWidget {
  const MapsScreen(
      {super.key,
      this.shareMode = false,
      this.initialLatitude,
      this.initialLongitude});

  final bool shareMode;
  final double? initialLatitude;
  final double? initialLongitude;

  @override
  State<MapsScreen> createState() => _MapsScreenState();
}

class _MapsScreenState extends State<MapsScreen> {
  final MapController _map = MapController();
  LatLng _center = const LatLng(55.7961, 49.1064);
  LatLng? _currentPosition;
  List<Map<String, dynamic>> _places = [];
  List<LatLng> _routePoints = [];
  String? _routeInfo;
  bool _loading = true;
  bool _locating = false;
  bool _routeLoading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialLatitude != null &&
        widget.initialLongitude != null &&
        widget.initialLatitude! >= -90 &&
        widget.initialLatitude! <= 90 &&
        widget.initialLongitude! >= -180 &&
        widget.initialLongitude! <= 180) {
      _center = LatLng(widget.initialLatitude!, widget.initialLongitude!);
    }
    _load();
  }

  Future<void> _load() async {
    final raw = await LocalDatabase.instance.getSetting('maps_saved_places');
    if (raw != null && raw.isNotEmpty) {
      try {
        _places = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) => e['lat'] is num && e['lng'] is num)
            .toList();
      } catch (_) {
        _places = [];
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() => LocalDatabase.instance.setting(
        'maps_saved_places',
        jsonEncode(_places),
      );

  Future<LatLng?> _getCurrentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Включите службы геолокации');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception('Нет разрешения на геолокацию');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
    return LatLng(position.latitude, position.longitude);
  }

  Future<void> _shareCurrentLocation() async {
    try {
      final point = _currentPosition ?? await _getCurrentPosition();
      if (!mounted || point == null) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Pal.c(0xFF211820),
          title: const Text('Отправить геопозицию?'),
          content: Text(
              'Будут отправлены точные координаты\n${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Продолжить')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      Navigator.pop(context, <String, dynamic>{
        'title': 'Моё местоположение',
        'description': 'Текущая геопозиция',
        'lat': point.latitude,
        'lng': point.longitude,
        'source': 'current',
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final point = await _getCurrentPosition();
      if (point == null || !mounted) return;
      setState(() {
        _currentPosition = point;
        _center = point;
      });
      _map.move(point, 15);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _buildRoute(Map<String, dynamic> place) async {
    if (_routeLoading) return;
    setState(() {
      _routeLoading = true;
      _error = null;
      _routeInfo = null;
    });
    try {
      final origin = _currentPosition ?? await _getCurrentPosition();
      if (origin == null)
        throw Exception('Не удалось определить начало маршрута');
      final destination = LatLng(
        (place['lat'] as num).toDouble(),
        (place['lng'] as num).toDouble(),
      );
      final uri = Uri.https(
        'router.project-osrm.org',
        '/route/v1/driving/${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}',
        {'overview': 'full', 'geometries': 'geojson', 'steps': 'false'},
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('Сервис маршрутов временно недоступен');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = data['routes'] as List?;
      if (routes == null || routes.isEmpty)
        throw Exception('Маршрут не найден');
      final route = routes.first as Map<String, dynamic>;
      final geometry = route['geometry'] as Map<String, dynamic>;
      final coordinates = geometry['coordinates'] as List;
      final points = coordinates
          .whereType<List>()
          .where((c) => c.length >= 2)
          .map(
              (c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
          .toList();
      if (points.length < 2)
        throw Exception('Сервис вернул некорректный маршрут');
      final distanceKm = ((route['distance'] as num).toDouble() / 1000);
      final durationMin = ((route['duration'] as num).toDouble() / 60).round();
      if (!mounted) return;
      setState(() {
        _currentPosition = origin;
        _routePoints = points;
        _routeInfo =
            '${distanceKm.toStringAsFixed(1)} км · около $durationMin мин · на автомобиле';
      });
      final bounds = LatLngBounds.fromPoints(points);
      _map.fitCamera(CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(48, 100, 48, 150),
      ));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _routeLoading = false);
    }
  }

  Future<void> _addPlace(LatLng point, {Map<String, dynamic>? existing}) async {
    final title = TextEditingController(text: '${existing?['title'] ?? ''}');
    final description =
        TextEditingController(text: '${existing?['description'] ?? ''}');
    var category = '${existing?['category'] ?? 'other'}';
    var colorKey = '${existing?['color'] ?? 'rose'}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refreshDialog) => AlertDialog(
          backgroundColor: Pal.c(0xFF211820),
          title: Text(existing == null ? 'Сохранить место' : 'Изменить место'),
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: title,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Название'),
            ),
            TextField(
              controller: description,
              decoration: const InputDecoration(labelText: 'Описание'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: category,
              decoration: const InputDecoration(labelText: 'Категория'),
              items: const [
                DropdownMenuItem(value: 'home', child: Text('Дом')),
                DropdownMenuItem(value: 'work', child: Text('Работа')),
                DropdownMenuItem(value: 'food', child: Text('Еда')),
                DropdownMenuItem(value: 'travel', child: Text('Интересное')),
                DropdownMenuItem(value: 'other', child: Text('Другое')),
              ],
              onChanged: (value) =>
                  refreshDialog(() => category = value ?? 'other'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: colorKey,
              decoration: const InputDecoration(labelText: 'Цвет метки'),
              items: const [
                DropdownMenuItem(value: 'rose', child: Text('Бордовый')),
                DropdownMenuItem(value: 'blue', child: Text('Синий')),
                DropdownMenuItem(value: 'green', child: Text('Зелёный')),
                DropdownMenuItem(value: 'amber', child: Text('Янтарный')),
              ],
              onChanged: (value) =>
                  refreshDialog(() => colorKey = value ?? 'rose'),
            ),
            const SizedBox(height: 8),
            Text(
              '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}',
              style: TextStyle(color: Pal.fg(0.6)),
            ),
          ])),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    setState(() {
      final updated = <String, dynamic>{
        ...?existing,
        'id':
            existing?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
        'title': title.text.trim(),
        'description': description.text.trim(),
        'category': category,
        'color': colorKey,
        'lat': point.latitude,
        'lng': point.longitude,
        'createdAt':
            existing?['createdAt'] ?? DateTime.now().millisecondsSinceEpoch,
      };
      if (existing == null) {
        _places.add(updated);
      } else {
        final index = _places.indexWhere((p) => p['id'] == existing['id']);
        if (index >= 0) _places[index] = updated;
      }
      _routePoints = [];
      _routeInfo = null;
    });
    await _save();
  }

  void _clearRoute() {
    setState(() {
      _routePoints = [];
      _routeInfo = null;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Карты'),
          actions: [
            IconButton(
              tooltip: 'Моё местоположение',
              onPressed: _locate,
              icon: _locating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
            ),
            if (widget.shareMode)
              IconButton(
                tooltip: 'Отправить моё местоположение',
                onPressed: _shareCurrentLocation,
                icon: const Icon(Icons.send),
              ),
            IconButton(
              tooltip: 'Сохранённые места',
              onPressed: _showPlaces,
              icon: const Icon(Icons.bookmarks_outlined),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Stack(children: [
                FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: _center,
                    initialZoom: 12,
                    onTap: (_, point) => _addPlace(point),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.example.svyaz_messenger',
                    ),
                    if (_routePoints.length > 1)
                      PolylineLayer(polylines: [
                        Polyline(
                          points: _routePoints,
                          strokeWidth: 5,
                          color: Pal.c(0xFFD36A8D),
                        ),
                      ]),
                    MarkerLayer(markers: [
                      for (final p in _places)
                        Marker(
                          point: LatLng(
                            (p['lat'] as num).toDouble(),
                            (p['lng'] as num).toDouble(),
                          ),
                          width: 42,
                          height: 42,
                          child: GestureDetector(
                            onTap: () => _showPlaceDetails(p),
                            child: Icon(
                              Icons.location_on,
                              color: _placeColor('${p['color'] ?? 'rose'}'),
                              size: 38,
                            ),
                          ),
                        ),
                      if (widget.initialLatitude != null &&
                          widget.initialLongitude != null)
                        Marker(
                          point: LatLng(widget.initialLatitude!,
                              widget.initialLongitude!),
                          width: 42,
                          height: 42,
                          child: Icon(Icons.location_on,
                              color: Pal.c(0xFFFFD166), size: 40),
                        ),
                      if (_currentPosition != null)
                        Marker(
                          point: _currentPosition!,
                          width: 22,
                          height: 22,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.blueAccent,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 3),
                              boxShadow: const [
                                BoxShadow(color: Colors.black45, blurRadius: 8),
                              ],
                            ),
                          ),
                        ),
                    ]),
                    RichAttributionWidget(attributions: [
                      TextSourceAttribution('© OpenStreetMap contributors'),
                    ]),
                  ],
                ),
                if (_error != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 12,
                    child: Material(
                      color: Pal.c(0xFF351322),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(_error!),
                      ),
                    ),
                  ),
                if (_routeInfo != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 12,
                    child: Card(
                      color: Pal.c(0xFF211820),
                      child: ListTile(
                        leading:
                            Icon(Icons.route, color: Pal.c(0xFFD36A8D)),
                        title: const Text('Маршрут построен'),
                        subtitle: Text(_routeInfo!),
                        trailing: IconButton(
                          tooltip: 'Убрать маршрут',
                          onPressed: _clearRoute,
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 14,
                  bottom: 14,
                  child: FloatingActionButton.extended(
                    onPressed: _locate,
                    icon: const Icon(Icons.my_location),
                    label: const Text('Моё место'),
                  ),
                ),
                Positioned(
                  right: 14,
                  bottom: 14,
                  child: FloatingActionButton(
                    onPressed: () => _addPlace(_center),
                    child: const Icon(Icons.add_location_alt_outlined),
                  ),
                ),
              ]),
      );

  String _categoryLabel(String key) => switch (key) {
        'home' => 'Дом',
        'work' => 'Работа',
        'food' => 'Еда',
        'travel' => 'Интересное',
        _ => 'Другое',
      };

  Color _placeColor(String key) => switch (key) {
        'blue' => Colors.lightBlueAccent,
        'green' => Colors.lightGreenAccent,
        'amber' => Colors.amberAccent,
        _ => Pal.c(0xFFD36A8D),
      };

  Future<void> _showPlaceDetails(Map<String, dynamic> place) async {
    final point = LatLng(
      (place['lat'] as num).toDouble(),
      (place['lng'] as num).toDouble(),
    );
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Pal.c(0xFF211820),
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: Icon(Icons.location_on,
                color: _placeColor('${place['color'] ?? 'rose'}')),
            title: Text('${place['title']}'),
            subtitle: Text(
                '${place['description'] ?? ''}\n${place['category'] ?? 'other'}'),
          ),
          if (widget.shareMode)
            ListTile(
              leading: Icon(Icons.send, color: Pal.c(0xFFD36A8D)),
              title: const Text('Отправить место в чат'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.pop(context, <String, dynamic>{
                  'title': place['title'] ?? 'Сохранённое место',
                  'description': place['description'] ?? '',
                  'lat': point.latitude,
                  'lng': point.longitude,
                  'source': 'saved',
                });
              },
            ),
          ListTile(
            leading: const Icon(Icons.directions),
            title: const Text('Построить маршрут'),
            onTap: () {
              Navigator.pop(ctx);
              _buildRoute(place);
            },
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Изменить место'),
            onTap: () {
              Navigator.pop(ctx);
              _addPlace(point, existing: place);
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _showPlaces() async {
    final search = TextEditingController();
    String categoryFilter = 'all';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Pal.c(0xFF211820),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final query = search.text.trim().toLowerCase();
          final filtered = _places.where((place) {
            final matchesQuery = query.isEmpty ||
                '${place['title'] ?? ''}'.toLowerCase().contains(query) ||
                '${place['description'] ?? ''}'.toLowerCase().contains(query);
            final matchesCategory = categoryFilter == 'all' ||
                '${place['category'] ?? 'other'}' == categoryFilter;
            return matchesQuery && matchesCategory;
          }).toList()
            ..sort((a, b) => '${a['title']}'
                .toLowerCase()
                .compareTo('${b['title']}'.toLowerCase()));

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * .78,
              child: Column(children: [
                const ListTile(
                  title: Text('Сохранённые места',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('Поиск и фильтрация личных меток'),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: search,
                    onChanged: (_) => refresh(() {}),
                    decoration: InputDecoration(
                      hintText: 'Название или описание',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: search.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                search.clear();
                                refresh(() {});
                              },
                              icon: const Icon(Icons.close),
                            ),
                      filled: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 40,
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    scrollDirection: Axis.horizontal,
                    children: [
                      ('all', 'Все'),
                      ('home', 'Дом'),
                      ('work', 'Работа'),
                      ('food', 'Еда'),
                      ('travel', 'Интересное'),
                      ('other', 'Другое'),
                    ]
                        .map((item) => Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 3),
                              child: ChoiceChip(
                                label: Text(item.$2),
                                selected: categoryFilter == item.$1,
                                onSelected: (_) =>
                                    refresh(() => categoryFilter = item.$1),
                              ),
                            ))
                        .toList(),
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(_places.isEmpty
                              ? 'Пока нет сохранённых мест'
                              : 'Ничего не найдено'),
                        )
                      : ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (_, i) {
                            final place = filtered[i];
                            final point = LatLng(
                              (place['lat'] as num).toDouble(),
                              (place['lng'] as num).toDouble(),
                            );
                            final description =
                                place['description']?.toString() ?? '';
                            final category =
                                place['category']?.toString() ?? 'other';
                            return ListTile(
                              leading: Icon(Icons.place,
                                  color: _placeColor(
                                      '${place['color'] ?? 'rose'}')),
                              title: Text('${place['title']}'),
                              subtitle: Text(
                                '$description · ${_categoryLabel(category)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () {
                                Navigator.pop(ctx);
                                _map.move(point, 16);
                                setState(() => _center = point);
                                _showPlaceDetails(place);
                              },
                              trailing: PopupMenuButton<String>(
                                onSelected: (action) async {
                                  if (action == 'route') {
                                    Navigator.pop(ctx);
                                    await _buildRoute(place);
                                  } else if (action == 'edit') {
                                    Navigator.pop(ctx);
                                    await _addPlace(point, existing: place);
                                    if (mounted) _showPlaces();
                                  } else if (action == 'delete') {
                                    setState(() => _places.removeWhere(
                                        (p) => p['id'] == place['id']));
                                    await _save();
                                    refresh(() {});
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                      value: 'route',
                                      child: Text('Маршрут сюда')),
                                  PopupMenuItem(
                                      value: 'edit', child: Text('Изменить')),
                                  PopupMenuItem(
                                      value: 'delete', child: Text('Удалить')),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ]),
            ),
          );
        },
      ),
    );
    search.dispose();
  }
}
