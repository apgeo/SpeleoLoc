import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:intl/intl.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_trip/cave_trip_history_list.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_origin_service.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/start_trip/start_trip_dialog.dart';

class CaveTripListPage extends ConsumerStatefulWidget {
  const CaveTripListPage({super.key, required this.caveUuid});
  final Uuid caveUuid;

  @override
  ConsumerState<CaveTripListPage> createState() => _CaveTripListPageState();
}

class _CaveTripListPageState extends ConsumerState<CaveTripListPage>
    with AppBarMenuMixin<CaveTripListPage>, ProductTourMixin<CaveTripListPage> {
  @override
  String get tourId => 'cave_trip_list';
  @override
  final tourKeys = TourKeySet(['toolbar', 'list', 'menu']);
  @override
  List<TourStepDef> get tourSteps => const [
    TourStepDef(
      keyId: 'toolbar',
      titleLocKey: 'tour_cave_trip_list_toolbar_title',
      bodyLocKey: 'tour_cave_trip_list_toolbar_body',
    ),
    TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_cave_trip_list_list_title',
      bodyLocKey: 'tour_cave_trip_list_list_body',
      align: ContentAlign.top,
    ),
    TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_cave_trip_list_menu_title',
      bodyLocKey: 'tour_cave_trip_list_menu_body',
    ),
  ];
  Cave? _cave;
  List<CaveTrip> _listedTrips = [];
  Map<Uuid, int> _pointCounts = {};

  /// Every trip of this cave, including the ones the list leaves out: the
  /// device records one trip at a time, so Stop belongs here only when that
  /// trip is one of these.
  Set<Uuid> _caveTripUuids = {};
  SilexgisReceivedTrips? _received;
  bool _loadFailed = false;

  // Kept from initState rather than read again in dispose: by the time
  // dispose runs, `ref` can no longer be used, and the read there threw —
  // leaving this page's listener attached to the long-lived service.
  late final CaveTripService _tripService;
  StreamSubscription<void>? _tripChangesSub;

  @override
  void initState() {
    super.initState();
    _load();
    // Trips can arrive while this page is open — an FTP sync finishing in
    // the background — so reload on any trip write, not only our own.
    _tripChangesSub = ref
        .read(caveTripRepositoryProvider)
        .watchTripChanges()
        .listen((_) => _onTripStateChanged());
    _tripService = ref.read(caveTripServiceProvider);
    _tripService.activeTripIdNotifier.addListener(_onTripStateChanged);
    _tripService.isPausedNotifier.addListener(_onTripStateChanged);
  }

  @override
  void dispose() {
    _tripChangesSub?.cancel();
    _tripService.activeTripIdNotifier.removeListener(_onTripStateChanged);
    _tripService.isPausedNotifier.removeListener(_onTripStateChanged);
    super.dispose();
  }

  void _onTripStateChanged() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    final Cave? cave;
    final List<CaveTrip> allTrips;
    final SilexgisReceivedTrips? received;
    final List<CaveTrip> listed;
    final Map<Uuid, int> counts = {};
    try {
      cave = await ref.read(caveRepositoryProvider).findById(widget.caveUuid);
      allTrips = await ref
          .read(caveTripRepositoryProvider)
          .getCaveTrips(widget.caveUuid);
      received = await ref.read(silexgisTripOriginServiceProvider).received();
      listed = CaveTripHistoryList.listed(allTrips, received);
      for (final trip in listed) {
        final points = await ref
            .read(caveTripRepositoryProvider)
            .getTripPoints(trip.uuid);
        counts[trip.uuid] = points.length;
      }
    } catch (e, st) {
      AppLogger.of(
        'CaveTripListPage',
      ).warning('loading the trips failed', e, st);
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (mounted) {
      setState(() {
        _loadFailed = false;
        _cave = cave;
        _listedTrips = listed;
        _caveTripUuids = {for (final trip in allTrips) trip.uuid};
        _pointCounts = counts;
        _received = received;
      });
    }
  }

  Future<void> _startTrip() async {
    final caveName = _cave?.title ?? '';
    final dateStr = DateFormat('yyyy/MM/dd').format(DateTime.now());
    final defaultTitle = '$caveName $dateStr';
    final existingTitles = await ref
        .read(caveTripRepositoryProvider)
        .getCaveTripTitles(widget.caveUuid);
    final suggestedTitle = CaveTripService.uniqueTripTitle(
      defaultTitle,
      existingTitles,
    );
    if (!mounted) return;
    final title = await showStartTripDialog(
      context,
      caveTitle: caveName,
      suggestedTitle: suggestedTitle,
    );
    if (title != null && mounted) {
      try {
        await ref
            .read(caveTripServiceProvider)
            .startTrip(widget.caveUuid, title);
      } on ValidationException {
        SnackBarService.showWarning(LocServ.inst.t('trip_start_other_running'));
        return;
      }
      if (mounted) {
        unawaited(_load());
      }
    }
  }

  Future<void> _stopTrip() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(LocServ.inst.t('trip_stop_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(LocServ.inst.t('yes')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(caveTripServiceProvider).stopTrip();
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('trip_stopped'));
        setState(() {});
      }
    }
  }

  Widget _buildToolbar() {
    final activeTripId = ref
        .read(caveTripServiceProvider)
        .activeTripIdNotifier
        .value;
    final isPaused = ref.read(caveTripServiceProvider).isPausedNotifier.value;
    final isActiveForThisCave =
        activeTripId != null && _caveTripUuids.contains(activeTripId);

    final buttons = <_ToolbarBtn>[];

    if (!isActiveForThisCave) {
      buttons.add(
        _ToolbarBtn(
          icon: Icons.play_circle,
          label: LocServ.inst.t('trip_start'),
          color: Colors.green,
          onTap: _startTrip,
        ),
      );
    } else {
      buttons.add(
        _ToolbarBtn(
          icon: Icons.stop_circle,
          label: LocServ.inst.t('trip_stop'),
          color: Colors.red,
          onTap: _stopTrip,
        ),
      );
      if (isPaused) {
        buttons.add(
          _ToolbarBtn(
            icon: Icons.play_circle,
            label: LocServ.inst.t('trip_resume'),
            color: Colors.green,
            onTap: () {
              ref.read(caveTripServiceProvider).resumeTrip();
              setState(() {});
            },
          ),
        );
      } else {
        buttons.add(
          _ToolbarBtn(
            icon: Icons.pause_circle,
            label: LocServ.inst.t('trip_pause'),
            color: Colors.orange,
            onTap: () {
              ref.read(caveTripServiceProvider).pauseTrip();
              setState(() {});
            },
          ),
        );
      }
      buttons.add(
        _ToolbarBtn(
          icon: Icons.route,
          label: LocServ.inst.t('trip_view'),
          color: Colors.blue,
          onTap: () async {
            await AppRoutes.pushCaveTrip(context, activeTripId);
            unawaited(_load());
          },
        ),
      );
    }

    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: buttons.map((b) {
          return InkWell(
            onTap: b.onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(b.icon, size: 40, color: b.color),
                  const SizedBox(height: 4),
                  Text(
                    b.label,
                    style: TextStyle(
                      fontSize: 12,
                      color: b.color,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildActiveTripCard(Uuid tripId) {
    return FutureBuilder<CaveTrip?>(
      future: ref.read(caveTripRepositoryProvider).findById(tripId),
      builder: (context, snap) {
        final trip = snap.data;
        if (trip == null) return const SizedBox.shrink();
        final isPaused = ref
            .read(caveTripServiceProvider)
            .isPausedNotifier
            .value;
        final pts = _pointCounts[trip.uuid] ?? 0;
        return Card(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          color: isPaused
              ? Colors.orange.withValues(alpha: 0.08)
              : Colors.green.withValues(alpha: 0.08),
          child: ListTile(
            leading: Icon(
              isPaused ? Icons.pause_circle : Icons.fiber_manual_record,
              color: isPaused ? Colors.orange : Colors.green,
            ),
            title: Text(
              trip.title,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              isPaused
                  ? LocServ.inst.t('trip_paused')
                  : '${LocServ.inst.t('trip_active')} · $pts ${LocServ.inst.t('trip_points')}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await AppRoutes.pushCaveTrip(context, tripId);
              unawaited(_load());
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeTripId = ref
        .read(caveTripServiceProvider)
        .activeTripIdNotifier
        .value;
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('trip_history')),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KeyedSubtree(key: tourKeys['toolbar'], child: _buildToolbar()),
          if (activeTripId != null) _buildActiveTripCard(activeTripId),
          if (_listedTrips.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                LocServ.inst.t('trip_history'),
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          Expanded(
            key: tourKeys['list'],
            child: _loadFailed
                ? LoadErrorView(onRetry: () => unawaited(_load()))
                : CaveTripHistoryList(
                    trips: _listedTrips,
                    pointCounts: _pointCounts,
                    received: _received,
                    emptyText: activeTripId != null
                        ? ''
                        : LocServ.inst.t('trip_no_history'),
                    onOpen: (trip) async {
                      await AppRoutes.pushCaveTrip(context, trip.uuid);
                      unawaited(_load());
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _ToolbarBtn {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _ToolbarBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
}
