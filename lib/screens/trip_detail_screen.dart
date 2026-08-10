import 'package:flutter/material.dart';

import '../database/app_database.dart';
import '../database/daos/attraction_dao.dart';
import '../database/daos/timeline_override_dao.dart';
import '../database/daos/trip_dao.dart';
import '../database/tables.dart';
import '../models/timeline_day.dart';
import 'map_picker_screen.dart';
import '../services/pace_config.dart';
import '../widgets/edit_trip_dialog.dart';
import '../services/open_router_service.dart';
import '../services/places_service.dart';
import '../services/timeline_service.dart';

class TripDetailScreen extends StatefulWidget {
  final Trip trip;

  const TripDetailScreen({super.key, required this.trip});

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen> {
  Trip? _trip;
  List<TimelineDay> _timeline = [];
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadTimeline();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade700),
    );
  }

  Future<void> _loadTimeline() async {
    try {
      final db = await getDatabase();
      final tripDao = TripDao(db);
      final attractionDao = AttractionDao(db);

      final trip = await tripDao.getTripById(widget.trip.id);
      final attractions = await attractionDao.listAttractionsByTrip(widget.trip.id);

      if (!mounted) return;

      if (trip == null) {
        setState(() { _error = 'Trip not found'; _loading = false; });
        return;
      }

      if (trip.startDate == null || trip.endDate == null) {
        setState(() { _trip = trip; _error = 'Add trip dates to see your plan'; _loading = false; });
        return;
      }

      if (attractions.isEmpty) {
        setState(() { _trip = trip; _error = 'Add attractions to see your plan'; _loading = false; });
        return;
      }

      final computed = TimelineService.computeTimeline(trip, attractions);
      final overrideDao = TimelineOverrideDao(db);
      final overrides = await overrideDao.loadOverridesByTrip(widget.trip.id);
      final baseTravel = travelMinutesForContext(parseTravelContext(trip.travelContext));
      final speedKmh = speedKmhForContext(parseTravelContext(trip.travelContext));
      final timeline = TimelineService.reapplyOverrides(
        computed, overrides,
        pace: trip.pace,
        baseTravel: baseTravel,
        speedKmh: speedKmh,
      );

      setState(() { _trip = trip; _timeline = timeline; _error = null; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = 'Failed to load timeline. Please try again.'; _loading = false; });
    }
  }

  Future<void> _handleReorder(int dayIndex, int oldIndex, int newIndex) async {
    final day = _timeline[dayIndex];
    final slots = List<TimelineSlot>.from(day.slots);
    final item = slots.removeAt(oldIndex);
    slots.insert(newIndex, item);

    try {
      final db = await getDatabase();
      await db.transaction(() async {
        final dao = TimelineOverrideDao(db);
        for (var i = 0; i < slots.length; i++) {
          await dao.upsertOverride(slots[i].attraction.id, dayIndex, i);
        }
      });
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to reorder attractions. Please try again.');
      return;
    }
    if (!mounted) return;
    _loadTimeline();
  }

  Future<void> _handleMoveDay(int dayIndex, int slotIndex, int direction) async {
    try {
      final db = await getDatabase();
      final dao = TimelineOverrideDao(db);
      final slot = _timeline[dayIndex].slots[slotIndex];
      final targetDay = dayIndex + direction;
      await dao.upsertOverride(slot.attraction.id, targetDay, 0);
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to move attraction. Please try again.');
      return;
    }
    if (!mounted) return;
    _loadTimeline();
  }

  Future<void> _editTripDialog(Trip trip) async {
    final result = await showEditTripDialog(context, trip);
    if (result == null) return;

    try {
      final db = await getDatabase();
      await TripDao(db).updateTrip(trip.id,
        name: result.name,
        destination: result.destination,
        startDate: result.startDate,
        endDate: result.endDate,
        pace: result.pace,
        travelContext: result.travelContext,
        isActive: result.isActive,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to update trip. Please try again.')),
      );
      return;
    }
    _loadTimeline();
  }

  Future<void> _deleteTripFromDetail(Trip trip) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete trip?'),
        content: Text('Delete "${trip.name}" and all its attractions?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final db = await getDatabase();
      await TripDao(db).deleteTrip(trip.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to delete trip. Please try again.')),
      );
      return;
    }
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  Future<void> _handleEditAttraction(int dayIndex, int slotIndex) async {
    final slot = _timeline[dayIndex].slots[slotIndex];
    final result = await showDialog<EditAttractionResult>(
      context: context,
      builder: (_) => _EditAttractionDialog(attraction: slot.attraction),
    );
    if (result == null) return;

    try {
      final db = await getDatabase();
      await AttractionDao(db).updateAttraction(slot.attraction.id,
        name: result.name,
        durationMin: result.durationMin,
        category: result.category,
        priority: result.priority,
        latitude: result.latitude,
        longitude: result.longitude,
        placeName: result.placeName,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to update attraction. Please try again.')),
      );
      return;
    }
    _loadTimeline();
  }

  Future<void> _handleResetDay(int dayIndex) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset day?'),
        content: const Text('Remove all manual adjustments for this day and restore the original computed plan?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset')),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final db = await getDatabase();
      await db.transaction(() async {
        final dao = TimelineOverrideDao(db);
        for (final slot in _timeline[dayIndex].slots) {
          await dao.deleteOverride(slot.attraction.id);
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to reset day. Please try again.')),
      );
      return;
    }
    _loadTimeline();
  }

  Future<void> _handleDelete(int slotIndex, int dayIndex) async {
    final slot = _timeline[dayIndex].slots[slotIndex];
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Remove from plan?'),
        content: Text('Remove "${slot.attraction.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final db = await getDatabase();
      await AttractionDao(db).deleteAttraction(slot.attraction.id);
      // FK cascade removes the attraction's overrides automatically.
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to remove attraction. Please try again.');
      return;
    }
    if (!mounted) return;
    _loadTimeline();
  }

  @override
  Widget build(BuildContext context) {
    final t = _trip ?? widget.trip;
    return Scaffold(
      appBar: AppBar(
        title: Text(t.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'Edit trip',
            onPressed: () => _editTripDialog(t),
          ),
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.red),
            tooltip: 'Delete trip',
            onPressed: () => _deleteTripFromDetail(t),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _buildPlaceholder()
              : _buildTimeline(),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _addAttraction(context),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildPlaceholder() {
    final t = _trip ?? widget.trip;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_error!.contains('dates') ? Icons.calendar_today : Icons.place, size: 48, color: Colors.grey),
            const SizedBox(height: 16),
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: Colors.grey)),
            if (_error!.contains('attractions') &&
                t.startDate != null &&
                t.endDate != null) ...[
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: () => _suggestForDay(0),
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Suggest attractions'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTimeline() {
    final t = _trip!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.destination, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text('${_formatDate(t.startDate)} → ${_formatDate(t.endDate)}', style: const TextStyle(color: Colors.grey)),
              Text('Pace: ${t.pace}', style: const TextStyle(color: Colors.grey)),
              if (t.startDate != null && t.endDate != null)
                Row(
                  children: [
                    Switch(
                      value: t.isActive,
                      onChanged: (v) async {
                        try {
                          final db = await getDatabase();
                          await TripDao(db).updateTrip(t.id, isActive: v);
                          if (!mounted) return;
                          setState(() {
                            _trip = _trip?.copyWith(isActive: v);
                          });
                        } catch (e) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Failed to update active status.')),
                          );
                        }
                      },
                      materialTapTargetSize:
                          MaterialTapTargetSize.shrinkWrap,
                    ),
                    const Text('Active trip',
                        style: TextStyle(fontSize: 13)),
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _timeline.length,
            itemBuilder: (context, index) {
              return _DaySection(
                key: ValueKey(_timeline[index].date),
                day: _timeline[index],
                dayIndex: index,
                dayNumber: index + 1,
                totalDays: _timeline.length,
                onReorder: (oldIdx, newIdx) => _handleReorder(index, oldIdx, newIdx),
                onMoveDay: (slotIdx, dir) => _handleMoveDay(index, slotIdx, dir),
                onDelete: (slotIdx) => _handleDelete(slotIdx, index),
                onEdit: (slotIdx) => _handleEditAttraction(index, slotIdx),
                onReset: () => _handleResetDay(index),
                onSuggest: () => _suggestForDay(index),
                onRecalculate: () => _recalculateDay(index),
              );
            },
          ),
        ),
      ],
    );
  }

  String _formatDate(DateTime? d) {
    if (d == null) return '—';
    return '${d.day}.${d.month}.${d.year}';
  }

  Future<void> _addAttraction(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _AddAttractionDialog(tripId: widget.trip.id),
    );
    if (result == true) _loadTimeline();
  }

  Future<void> _suggestForDay(int dayIndex) async {
    final t = _trip;
    if (t == null) return;
    final day = _timeline[dayIndex];
    final existing = day.slots.map((s) => s.attraction).toList();
    final pace = parsePace(t.pace).config;

    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _AiSuggestionsDialog(
        tripId: t.id,
        trip: t,
        day: day,
        existingAttractions: existing,
        pace: pace,
      ),
    );
    if (result == true && mounted) _loadTimeline();
  }

  Future<void> _recalculateDay(int dayIndex) async {
    final t = _trip;
    if (t == null) return;
    final day = _timeline[dayIndex];
    if (day.slots.length < 2) return; // nothing to reorder

    try {
      final pace = parsePace(t.pace).config;
      final reorderedIds = await getOpenRouterService().recalculateDay(
        trip: t,
        day: day,
        pace: pace,
      );

      if (!mounted) return;

      // reapplyOverrides sorts overridden items first, then non-overridden
      // items in original position order. To make AI's order stick, we
      // must write overrides for ALL attractions in the day.
      final db = await getDatabase();
      await db.transaction(() async {
        final dao = TimelineOverrideDao(db);
        for (var i = 0; i < reorderedIds.length; i++) {
          await dao.upsertOverride(reorderedIds[i], dayIndex, i);
        }
      });

      if (!mounted) return;
      _loadTimeline();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Day recalculated')),
      );
    } on AiRateLimitException {
      if (!mounted) return;
      _showError('Daily request limit reached. Try again later.');
    } on AiApiException {
      if (!mounted) return;
      _showError('AI service unavailable. Please try again.');
    } on AiNetworkException {
      if (!mounted) return;
      _showError('No internet connection. Check your network and retry.');
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to recalculate day. Please try again.');
    }
  }
}

/// A single day section in the timeline — interactive with intensity bar
/// and Keep Together toggle (S-05).
class _DaySection extends StatefulWidget {
  final TimelineDay day;
  final int dayIndex;
  final int dayNumber;
  final int totalDays;
  final void Function(int oldIndex, int newIndex) onReorder;
  final void Function(int slotIndex, int direction) onMoveDay;
  final void Function(int slotIndex) onDelete;
  final void Function(int slotIndex) onEdit;
  final VoidCallback onReset;
  final VoidCallback? onSuggest;
  final VoidCallback? onRecalculate;

  const _DaySection({
    super.key,
    required this.day,
    required this.dayIndex,
    required this.dayNumber,
    required this.totalDays,
    required this.onReorder,
    required this.onMoveDay,
    required this.onDelete,
    required this.onEdit,
    required this.onReset,
    this.onSuggest,
    this.onRecalculate,
  });

  @override
  State<_DaySection> createState() => _DaySectionState();
}

class _DaySectionState extends State<_DaySection> {
  bool _keepTogether = false;

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final dateStr = '${day.date.day}.${day.date.month}.${day.date.year}';
    final hours = day.totalMin ~/ 60;
    final mins = day.totalMin % 60;

    final intensityColor = switch (day.intensity) {
      DayIntensity.low => Colors.green,
      DayIntensity.medium => Colors.amber,
      DayIntensity.high => Colors.orange,
    };

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Intensity bar (S-05)
          Container(height: 4, color: intensityColor),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: day.overstuffed ? Colors.red.shade50 : Colors.blue.shade50,
              borderRadius: day.overstuffed
                  ? BorderRadius.zero
                  : const BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text('Day ${widget.dayNumber} — $dateStr', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                IconButton(
                  icon: const Icon(Icons.restore, size: 20),
                  tooltip: 'Reset day',
                  onPressed: widget.onReset,
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: Icon(_keepTogether ? Icons.lock : Icons.lock_open, size: 20),
                  tooltip: _keepTogether ? 'Warning hidden' : 'Show warning',
                  onPressed: () => setState(() => _keepTogether = !_keepTogether),
                  visualDensity: VisualDensity.compact,
                ),
                Text('${hours}h ${mins}m', style: TextStyle(color: day.overstuffed ? Colors.red : Colors.grey.shade700, fontWeight: FontWeight.w500)),
                if (widget.onSuggest != null && day.intensity != DayIntensity.high)
                  IconButton(
                    icon: const Icon(Icons.auto_awesome, size: 20),
                    tooltip: 'Suggest attractions',
                    onPressed: widget.onSuggest,
                    visualDensity: VisualDensity.compact,
                  ),
                if (widget.onRecalculate != null && day.slots.length >= 2)
                  IconButton(
                    icon: const Icon(Icons.auto_fix_high, size: 20),
                    tooltip: 'Recalculate day',
                    onPressed: widget.onRecalculate,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
          if (day.overstuffed && !_keepTogether)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.red.shade100,
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.red, size: 20),
                  SizedBox(width: 8),
                  Expanded(child: Text('This day is overstuffed', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w500))),
                ],
              ),
            ),
          if (day.overstuffed && _keepTogether)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.blue.shade50,
              child: const Row(
                children: [
                  Icon(Icons.lock, color: Colors.blue, size: 18),
                  SizedBox(width: 8),
                  Expanded(child: Text('Overstuffing warning hidden', style: TextStyle(color: Colors.blue, fontSize: 13))),
                ],
              ),
            ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: day.slots.length,
            onReorderItem: widget.onReorder,
            proxyDecorator: (child, index, animation) => Material(elevation: 4, child: child),
            itemBuilder: (context, index) {
              final slot = day.slots[index];
              return _SlotTile(
                key: ValueKey(slot.attraction.id),
                slot: slot,
                dayIndex: widget.dayIndex,
                slotIndex: index,
                totalDays: widget.totalDays,
                onMoveDay: widget.onMoveDay,
                onDelete: widget.onDelete,
                onEdit: widget.onEdit,
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Interactive attraction slot with move-day and delete buttons.
class _SlotTile extends StatelessWidget {
  final TimelineSlot slot;
  final int dayIndex;
  final int slotIndex;
  final int totalDays;
  final void Function(int slotIndex, int direction) onMoveDay;
  final void Function(int slotIndex) onDelete;
  final void Function(int slotIndex) onEdit;

  const _SlotTile({
    super.key,
    required this.slot,
    required this.dayIndex,
    required this.slotIndex,
    required this.totalDays,
    required this.onMoveDay,
    required this.onDelete,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: _categoryIcon(slot.attraction.category),
      title: Row(
        children: [
          Expanded(child: Text(slot.attraction.name)),
          if (slot.isMustHave) const Icon(Icons.star, size: 18, color: Colors.amber),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${slot.startTime} · ${slot.attraction.category} · ${slot.attraction.durationMin} min', style: const TextStyle(fontSize: 13)),
          if (slot.travelFromPrevMin != null) Text('← ${slot.travelFromPrevMin} min travel', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
        ],
      ),
      isThreeLine: slot.travelFromPrevMin != null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(icon: const Icon(Icons.edit, size: 18), onPressed: () => onEdit(slotIndex), tooltip: 'Edit attraction', visualDensity: VisualDensity.compact),
          if (dayIndex > 0)
            IconButton(icon: const Icon(Icons.arrow_back, size: 18), onPressed: () => onMoveDay(slotIndex, -1), tooltip: 'Move to previous day', visualDensity: VisualDensity.compact),
          if (dayIndex < totalDays - 1)
            IconButton(icon: const Icon(Icons.arrow_forward, size: 18), onPressed: () => onMoveDay(slotIndex, 1), tooltip: 'Move to next day', visualDensity: VisualDensity.compact),
          IconButton(icon: const Icon(Icons.close, size: 18, color: Colors.red), onPressed: () => onDelete(slotIndex), tooltip: 'Remove from plan', visualDensity: VisualDensity.compact),
        ],
      ),
    );
  }

  Icon _categoryIcon(String? category) {
    return switch (category) {
      'museum' => const Icon(Icons.account_balance),
      'restaurant' => const Icon(Icons.restaurant),
      'nature' => const Icon(Icons.park),
      'landmark' => const Icon(Icons.place),
      _ => const Icon(Icons.place),
    };
  }
}

// ── _AddAttractionDialog ──

class _AddAttractionDialog extends StatefulWidget {
  final int tripId;
  const _AddAttractionDialog({required this.tripId});
  @override
  State<_AddAttractionDialog> createState() => _AddAttractionDialogState();
}

class _AddAttractionDialogState extends State<_AddAttractionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _durationController = TextEditingController();
  AttractionCategory _category = AttractionCategory.other;
  int _priority = 1;
  double? _latitude;
  double? _longitude;
  String? _placeName;
  bool _showLocation = false;

  @override
  void dispose() {
    _nameController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    try {
      final db = await getDatabase();
      final dao = AttractionDao(db);
      final existing = await dao.listAttractionsByTrip(widget.tripId);
      await dao.createAttraction(
        name: _nameController.text.trim(),
        durationMin: int.parse(_durationController.text.trim()),
        tripId: widget.tripId, category: _category, priority: _priority,
        position: existing.length,
        latitude: _latitude,
        longitude: _longitude,
        placeName: _placeName,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to save attraction. Please try again.')),
      );
      return;
    }
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Attraction'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(controller: _nameController, decoration: const InputDecoration(labelText: 'Name *'), validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null),
            DropdownButtonFormField<AttractionCategory>(initialValue: _category, decoration: const InputDecoration(labelText: 'Category'), items: AttractionCategory.values.map((c) => DropdownMenuItem(value: c, child: Text(c.name[0].toUpperCase() + c.name.substring(1)))).toList(), onChanged: (v) { if (v != null) setState(() => _category = v); }),
            TextFormField(controller: _durationController, decoration: const InputDecoration(labelText: 'Duration (minutes) *'), keyboardType: TextInputType.number, validator: (v) { if (v == null || v.trim().isEmpty) return 'Duration is required'; final n = int.tryParse(v.trim()); if (n == null || n <= 0) return 'Must be a positive number'; return null; }),
            DropdownButtonFormField<int>(initialValue: _priority, decoration: const InputDecoration(labelText: 'Priority'), items: const [DropdownMenuItem(value: 0, child: Text('Must-have')), DropdownMenuItem(value: 1, child: Text('Nice-to-have')), DropdownMenuItem(value: 2, child: Text('Optional'))], onChanged: (v) { if (v != null) setState(() => _priority = v); }),
            CheckboxListTile(
              title: const Text('Add location (optional)', style: TextStyle(fontSize: 14)),
              value: _showLocation,
              onChanged: (v) => setState(() => _showLocation = v ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
            if (_showLocation) ...[
              if (_latitude != null && _longitude != null)
                ListTile(
                  leading: const Icon(Icons.location_on, color: Colors.green),
                  title: Text(_placeName ?? '${_latitude!.toStringAsFixed(4)}, ${_longitude!.toStringAsFixed(4)}'),
                  subtitle: _placeName != null
                      ? Text('${_latitude!.toStringAsFixed(4)}, ${_longitude!.toStringAsFixed(4)}',
                          style: const TextStyle(fontSize: 12))
                      : null,
                  trailing: IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() { _latitude = null; _longitude = null; _placeName = null; }),
                  ),
                  dense: true,
                ),
              ElevatedButton.icon(
                onPressed: () async {
                  final result = await MapPickerScreen.show(
                    context,
                    searchQuery: _nameController.text.trim(),
                  );
                  if (result != null && mounted) {
                    setState(() {
                      _latitude = result.coordinates.latitude;
                      _longitude = result.coordinates.longitude;
                      _placeName = result.name;
                      // Pre-fill name if user hasn't typed one yet.
                      if (_nameController.text.trim().isEmpty) {
                        _nameController.text = result.name;
                      }
                    });
                  }
                },
                icon: const Icon(Icons.map),
                label: const Text('Pick on map'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

// ── Edit Attraction Dialog ──

class EditAttractionResult {
  final String name;
  final int durationMin;
  final AttractionCategory category;
  final int priority;
  final double? latitude;
  final double? longitude;
  final String? placeName;

  const EditAttractionResult({
    required this.name,
    required this.durationMin,
    required this.category,
    required this.priority,
    this.latitude,
    this.longitude,
    this.placeName,
  });
}

class _EditAttractionDialog extends StatefulWidget {
  final Attraction attraction;
  const _EditAttractionDialog({required this.attraction});

  @override
  State<_EditAttractionDialog> createState() => _EditAttractionDialogState();
}

class _EditAttractionDialogState extends State<_EditAttractionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _durCtrl;
  late AttractionCategory _cat;
  late int _prio;
  double? _lat;
  double? _lng;
  String? _placeName;

  @override
  void initState() {
    super.initState();
    final a = widget.attraction;
    _nameCtrl = TextEditingController(text: a.name);
    _durCtrl = TextEditingController(text: a.durationMin.toString());
    try {
      _cat = AttractionCategory.values.byName(a.category);
    } on ArgumentError {
      _cat = AttractionCategory.other;
    }
    _prio = a.priority;
    _lat = a.latitude;
    _lng = a.longitude;
    _placeName = a.placeName;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _durCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final dur = int.tryParse(_durCtrl.text.trim());
    if (dur == null || dur <= 0) return;
    Navigator.pop(
      context,
      EditAttractionResult(
        name: _nameCtrl.text.trim(),
        durationMin: dur,
        category: _cat,
        priority: _prio,
        latitude: _lat,
        longitude: _lng,
        placeName: _placeName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Attraction'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _durCtrl,
                decoration: const InputDecoration(labelText: 'Duration (minutes)'),
                keyboardType: TextInputType.number,
                validator: (v) {
                  final dur = int.tryParse(v?.trim() ?? '');
                  if (dur == null || dur <= 0) return 'Must be a positive number';
                  return null;
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<AttractionCategory>(
                initialValue: _cat,
                decoration: const InputDecoration(labelText: 'Category'),
                items: AttractionCategory.values
                    .map((c) => DropdownMenuItem(
                          value: c,
                          child: Text(c.name[0].toUpperCase() + c.name.substring(1)),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _cat = v);
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: _prio,
                decoration: const InputDecoration(labelText: 'Priority'),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Must-have')),
                  DropdownMenuItem(value: 1, child: Text('Nice-to-have')),
                  DropdownMenuItem(value: 2, child: Text('Optional')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _prio = v);
                },
              ),
              const SizedBox(height: 12),
              if (_lat != null && _lng != null)
                ListTile(
                  leading: const Icon(Icons.location_on, color: Colors.green),
                  title: Text(_placeName ??
                      '${_lat!.toStringAsFixed(4)}, ${_lng!.toStringAsFixed(4)}'),
                  subtitle: _placeName != null
                      ? Text('${_lat!.toStringAsFixed(4)}, ${_lng!.toStringAsFixed(4)}',
                          style: const TextStyle(fontSize: 12))
                      : null,
                  trailing: IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() {
                      _lat = null;
                      _lng = null;
                      _placeName = null;
                    }),
                  ),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ElevatedButton.icon(
                onPressed: () async {
                  final result = await MapPickerScreen.show(
                    context,
                    searchQuery: _nameCtrl.text.trim(),
                  );
                  if (result != null && mounted) {
                    setState(() {
                      _lat = result.coordinates.latitude;
                      _lng = result.coordinates.longitude;
                      _placeName = result.name;
                      if (_nameCtrl.text.trim().isEmpty) {
                        _nameCtrl.text = result.name;
                      }
                    });
                  }
                },
                icon: const Icon(Icons.map),
                label: const Text('Pick on map'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

/// Dialog showing AI-suggested attractions for a day, with multi-select
/// and add-to-trip flow. Coordinates are resolved via Places API after add.
class _AiSuggestionsDialog extends StatefulWidget {
  final int tripId;
  final Trip trip;
  final TimelineDay day;
  final List<Attraction> existingAttractions;
  final PaceConfig pace;

  const _AiSuggestionsDialog({
    required this.tripId,
    required this.trip,
    required this.day,
    required this.existingAttractions,
    required this.pace,
  });

  @override
  State<_AiSuggestionsDialog> createState() => _AiSuggestionsDialogState();
}

class _AiSuggestionsDialogState extends State<_AiSuggestionsDialog> {
  bool _loading = true;
  String? _error;
  List<SuggestionAttraction> _suggestions = [];
  final Set<int> _selected = {};

  @override
  void initState() {
    super.initState();
    _fetchSuggestions();
  }

  Future<void> _fetchSuggestions() async {
    try {
      final result = await getOpenRouterService().suggestForDay(
        trip: widget.trip,
        day: widget.day,
        existingAttractions: widget.existingAttractions,
        pace: widget.pace,
      );
      if (!mounted) return;
      setState(() {
        _suggestions = result.attractions;
        _loading = false;
      });
    } on AiRateLimitException {
      if (!mounted) return;
      setState(() {
        _error = 'Daily request limit reached.\nTry again later.';
        _loading = false;
      });
    } on AiApiException {
      if (!mounted) return;
      setState(() {
        _error = 'AI service unavailable.\nPlease try again.';
        _loading = false;
      });
    } on AiNetworkException {
      if (!mounted) return;
      setState(() {
        _error = 'No internet connection.\nCheck your network and retry.';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Something went wrong.\nPlease try again.';
        _loading = false;
      });
    }
  }

  Future<void> _addSelected() async {
    if (_selected.isEmpty) return;
    final db = await getDatabase();
    final dao = AttractionDao(db);

    // Create all selected attractions first.
    final created = <int, SuggestionAttraction>{};
    for (final idx in _selected) {
      final s = _suggestions[idx];
      final cat = _parseCategory(s.category);
      final id = await dao.createAttraction(
        name: s.name,
        durationMin: s.estimatedDurationMin,
        tripId: widget.tripId,
        category: cat,
        description: s.reason,
        placeName: s.placeName,
      );
      created[id] = s;
    }

    // Resolve coordinates in parallel for attractions with placeName.
    final futures = <Future<void>>[];
    for (final entry in created.entries) {
      final attrId = entry.key;
      final s = entry.value;
      if (s.placeName != null && s.placeName!.isNotEmpty) {
        futures.add(() async {
          final predictions =
              await getPlacesService().autocomplete(s.placeName!);
          if (predictions.isEmpty) return;
          final details =
              await getPlacesService().details(predictions.first.placeId);
          if (details == null) return;
          await dao.updateAttraction(
            attrId,
            latitude: details.latitude,
            longitude: details.longitude,
            placeName: details.name,
          );
        }());
      }
    }
    await Future.wait(futures);

    if (mounted) Navigator.pop(context, true);
  }

  AttractionCategory _parseCategory(String raw) {
    try {
      return AttractionCategory.values.byName(raw.toLowerCase().trim());
    } on ArgumentError {
      const aliases = {
        'museums': AttractionCategory.museum,
        'restaurants': AttractionCategory.restaurant,
        'restauracja': AttractionCategory.restaurant,
        'muzeum': AttractionCategory.museum,
        'natura': AttractionCategory.nature,
        'zabytek': AttractionCategory.landmark,
      };
      return aliases[raw.toLowerCase().trim()] ?? AttractionCategory.other;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('AI Suggestions'),
      content: SizedBox(
        width: double.maxFinite,
        child: _buildContent(),
      ),
      actions: _buildActions(),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Asking AI for suggestions...'),
          ],
        ),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40, color: Colors.red),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
          ],
        ),
      );
    }

    if (_suggestions.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Text('No suggestions found for this day.',
            textAlign: TextAlign.center),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      itemCount: _suggestions.length,
      itemBuilder: (context, index) {
        final s = _suggestions[index];
        final catLabel =
            s.category[0].toUpperCase() + s.category.substring(1);
        return CheckboxListTile(
          value: _selected.contains(index),
          onChanged: (v) {
            setState(() {
              if (v == true) {
                _selected.add(index);
              } else {
                _selected.remove(index);
              }
            });
          },
          title: Text(s.name,
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
              '${s.estimatedDurationMin}min · $catLabel · ${s.priceTier}\n${s.reason}'),
          controlAffinity: ListTileControlAffinity.leading,
        );
      },
    );
  }

  List<Widget>? _buildActions() {
    if (_loading) {
      return [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'))
      ];
    }
    if (_error != null) {
      return [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () {
            setState(() {
              _loading = true;
              _error = null;
            });
            _fetchSuggestions();
          },
          child: const Text('Retry'),
        ),
      ];
    }
    return [
      TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel')),
      ElevatedButton(
        onPressed: _selected.isEmpty ? null : _addSelected,
        child: Text('Add selected (${_selected.length})'),
      ),
    ];
  }
}
