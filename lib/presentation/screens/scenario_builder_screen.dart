import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/biophysics_utils.dart';
import '../../core/debug_log.dart';
import '../../l10n/app_localizations.dart';
import '../../domain/models/default_simulation_profile.dart';
import '../../domain/models/scenario.dart';
import '../../domain/models/soil_profile.dart';
import '../providers/simulation_provider.dart';

class ScenarioBuilderScreen extends ConsumerStatefulWidget {
  const ScenarioBuilderScreen({super.key});

  @override
  ConsumerState<ScenarioBuilderScreen> createState() =>
      _ScenarioBuilderScreenState();
}

class _ScenarioBuilderScreenState extends ConsumerState<ScenarioBuilderScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Scenario metadata & duration
  String _title = '';
  String _desc = '';
  double _durationDays = 30.0;

  // Soil profile overrides (topsoil A1 + realistic B1/C1 horizons)
  String _soilType = 'loam'; // sand, loam, clay
  double _initialWater = 0.25;
  double _initialNitrate = 15.0;
  double _initialPh = 6.5;
  double _initialOrganicCarbon = 25.5;

  // Atmosphere / weatherData overrides
  double _airTempC = 20.0;
  double _precipitation = 0.0; // mm/h
  double _relativeHumidity = 0.55; // 0.20 - 0.95
  double _solarRadiation = 560.0; // W/m²

  // Cultivation plan builder
  final List<CultivationEvent> _cultivationPlan = [];
  double _eventTime = 5.0;
  String _eventType = 'fertilize';
  double _eventAmount = 25.0;

  // Tutorial highlights builder (supports all 7 Nanovision microscope targets)
  final List<ScenarioTutorialStep> _tutorialSteps = [];
  double _tutTime = 1.0;
  String _tutTarget = 'leaf';
  String _tutTitle = '';
  String _tutDesc = '';

  // Pre-calculation progress
  bool _isCalculating = false;
  bool _calcCancelled = false;
  double _calcProgress = 0.0;

  late final TextEditingController _titleController;
  late final TextEditingController _descController;
  late final TextEditingController _tutTitleController;
  late final TextEditingController _tutDescController;
  bool _defaultsInitialized = false;

  double get _selectedPorosity => switch (_soilType) {
    'sand' => 0.38,
    'clay' => 0.50,
    _ => 0.45,
  };

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _titleController = TextEditingController();
    _descController = TextEditingController();
    _tutTitleController = TextEditingController();
    _tutDescController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_defaultsInitialized) return;
    _defaultsInitialized = true;
    final l10n = AppLocalizations.of(context)!;
    _title = l10n.scenarioTitle;
    _desc = l10n.customScenarioDesc;
    _tutTitle = l10n.tutTargetLeaf;
    _tutDesc = l10n.transpirationDesc;
    _titleController.text = _title;
    _descController.text = _desc;
    _tutTitleController.text = _tutTitle;
    _tutDescController.text = _tutDesc;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _tutTitleController.dispose();
    _tutDescController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  void _updateDuration(double days) {
    setState(() {
      _durationDays = days;
      if (_eventTime > _durationDays) _eventTime = _durationDays;
      if (_tutTime > _durationDays) _tutTime = _durationDays;
    });
  }

  void _updateSoilType(String soilType) {
    setState(() {
      _soilType = soilType;
      final maxWater = (_selectedPorosity - 0.02).clamp(0.1, 0.48);
      if (_initialWater > maxWater) _initialWater = maxWater;
    });
  }

  void _addCultivationEvent() {
    setState(() {
      _cultivationPlan.add(
        CultivationEvent(
          executionTime: _eventTime * 86400,
          type: _eventType,
          amount: _eventType == 'till' ? 0.0 : _eventAmount,
          layerId: 'A1',
        ),
      );
      _cultivationPlan.sort(
        (a, b) => a.executionTime.compareTo(b.executionTime),
      );
    });
  }

  void _addTutorialStep() {
    final l10n = AppLocalizations.of(context)!;
    final title = _tutTitle.trim().isEmpty
        ? _localizedTargetLabel(_tutTarget, l10n)
        : _tutTitle.trim();
    setState(() {
      _tutorialSteps.add(
        ScenarioTutorialStep(
          triggerTime: _tutTime * 86400,
          targetId: _tutTarget,
          title: title,
          description: _tutDesc.trim(),
        ),
      );
      _tutorialSteps.sort((a, b) => a.triggerTime.compareTo(b.triggerTime));
    });
  }

  String _localizedEventLabel(String type, AppLocalizations l10n) {
    return switch (type) {
      'fertilize' => l10n.actionFertilize,
      'till' => l10n.actionTill,
      'water' => l10n.actionWater,
      _ => type.toUpperCase(),
    };
  }

  String _eventAmountUnit(String type) {
    return switch (type) {
      'fertilize' => 'kg/ha',
      'water' => 'mm',
      _ => '',
    };
  }

  String _localizedTargetLabel(String target, AppLocalizations l10n) {
    return switch (target) {
      'leaf' => l10n.tutTargetLeaf,
      'stem' => l10n.stem,
      'apicalMeristem' => l10n.apicalMeristem,
      'root' => l10n.tutTargetRoot,
      'rhizosphere' => l10n.tutTargetRhizosphere,
      'microbe' => l10n.microbes,
      'soilStructure' => l10n.tutTargetSoil,
      _ => target,
    };
  }

  Scenario _buildScenario() {
    final l10n = AppLocalizations.of(context)!;
    final baseProfile = defaultSoilProfile();
    final (
      double kSat,
      double porosity,
      double bulkDensity,
      double clayFraction,
      double sandFraction,
    ) = switch (_soilType) {
      'sand' => (1e-4, 0.38, 1550.0, 0.08, 0.78),
      'clay' => (1e-7, 0.50, 1320.0, 0.52, 0.16),
      _ => (1e-6, 0.45, 1400.0, 0.22, 0.40),
    };
    final siltFraction = (1.0 - clayFraction - sandFraction).clamp(0.0, 1.0);
    final topTexture = BiophysicsUtils.getSoilTextureClass(
      sandFraction,
      siltFraction,
      clayFraction,
    );
    final topVg = BiophysicsUtils.getVGParams(topTexture);
    final airTempK = _airTempC + 273.15;
    // _initialOrganicCarbon is configured in g/kg; SoilLayer carbon pools are in kg/m³.
    final topSocKgM3 = (_initialOrganicCarbon * bulkDensity / 1000.0).clamp(
      0.5,
      500.0,
    );
    final topPom = (topSocKgM3 * 0.10).clamp(0.2, topSocKgM3 * 0.5);
    final topMaom = (topSocKgM3 - topPom).clamp(0.0, 500.0);

    // Build a realistic 3-horizon profile (A1, B1, C1) so hydrology, root
    // growth, and leaching behave identically to built-in scenarios.
    final layers = baseProfile.layers.asMap().entries.map((entry) {
      final index = entry.key;
      final layer = entry.value;
      if (index == 0) {
        final topWater = _initialWater.clamp(topVg.thetaR + 0.01, porosity - 0.01);
        final topHeatCapacity =
            (1.0 - porosity) * 1.94e6 + topWater * 4.186e6;
        return layer.copyWith(
          kSat: kSat,
          porosity: porosity,
          thetaR: topVg.thetaR,
          vgAlpha: topVg.alpha,
          vgN: topVg.n,
          bulkDensity: bulkDensity,
          clayFraction: clayFraction,
          sandFraction: sandFraction,
          siltFraction: siltFraction,
          waterContent: topWater,
          temperature: airTempK,
          heatCapacity: topHeatCapacity,
          ph: _initialPh,
          nitrateContent: _initialNitrate,
          nitrogenContent: _initialNitrate + layer.ammoniumContent,
          organicCarbon: topSocKgM3,
          particulateOrganicMatter: topPom,
          labileCarbon: topPom,
          mineralAssociatedOrganicMatter: topMaom,
          stableCarbon: topMaom,
        );
      }
      final subPorosity = (porosity - 0.04 * index).clamp(0.32, 0.48);
      final rawClay = (clayFraction + 0.05 * index).clamp(0.05, 0.65);
      final rawSand = (sandFraction - 0.04 * index).clamp(0.10, 0.85);
      final rawSilt = siltFraction.clamp(0.0, 1.0);
      final texSum = rawClay + rawSand + rawSilt;
      final subClay = rawClay / texSum;
      final subSand = rawSand / texSum;
      final subSilt = (1.0 - subClay - subSand).clamp(0.0, 1.0);
      final subVg = BiophysicsUtils.getVGParams(
        BiophysicsUtils.getSoilTextureClass(subSand, subSilt, subClay),
      );
      final subWater = (_initialWater + 0.04 * index).clamp(
        subVg.thetaR + 0.01,
        subPorosity - 0.01,
      );
      final subBulkDensity = (bulkDensity + 120.0 * index).clamp(1100.0, 1850.0);
      final subHeatCapacity =
          (1.0 - subPorosity) * 1.94e6 + subWater * 4.186e6;
      return layer.copyWith(
        kSat: kSat * (index == 1 ? 0.5 : 0.25),
        porosity: subPorosity,
        thetaR: subVg.thetaR,
        vgAlpha: subVg.alpha,
        vgN: subVg.n,
        bulkDensity: subBulkDensity,
        clayFraction: subClay,
        sandFraction: subSand,
        siltFraction: subSilt,
        waterContent: subWater,
        temperature: (airTempK - 2.0 * index).clamp(275.15, 315.15),
        heatCapacity: subHeatCapacity,
        ph: (_initialPh + 0.25 * index).clamp(4.5, 8.5),
      );
    }).toList();

    final customProfile = SoilProfile(
      id: 'custom',
      name: _title.trim().isEmpty ? l10n.scenarioTitle : _title.trim(),
      layers: layers,
      surfaceAlbedo: baseProfile.surfaceAlbedo,
      slope: baseProfile.slope,
    );

    return Scenario(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      title: _title.trim().isEmpty ? l10n.scenarioTitle : _title.trim(),
      description: _desc.trim().isEmpty ? l10n.customScenarioDesc : _desc.trim(),
      initialProfile: customProfile,
      weatherData: {
        'precip': _precipitation,
        'temp': airTempK,
        'rh': _relativeHumidity,
        'solar': _solarRadiation,
      },
      cultivationPlan: List<CultivationEvent>.of(_cultivationPlan),
      tutorialSteps: List<ScenarioTutorialStep>.of(_tutorialSteps),
      features: [
        _soilType.toUpperCase(),
        '${_durationDays.toInt()} d',
        '${_solarRadiation.round()} W/m²',
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return PopScope(
      canPop: !_isCalculating,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.buildScenarioTitle),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(icon: const Icon(Icons.tune), text: l10n.parametersTab),
              Tab(
                icon: const Icon(Icons.agriculture),
                text: _cultivationPlan.isEmpty
                    ? l10n.actionsTab
                    : '${l10n.actionsTab} (${_cultivationPlan.length})',
              ),
              Tab(
                icon: const Icon(Icons.school),
                text: _tutorialSteps.isEmpty
                    ? l10n.tutorialTab
                    : '${l10n.tutorialTab} (${_tutorialSteps.length})',
              ),
            ],
          ),
        ),
        body: Stack(
          children: [
            TabBarView(
              controller: _tabController,
              children: [
                _buildParamTab(theme, l10n),
                _buildCultivationTab(theme, l10n),
                _buildTutorialTab(theme, l10n),
              ],
            ),
            if (_isCalculating)
              Positioned.fill(child: _buildCalculationOverlay(theme, l10n)),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(
                top: BorderSide(
                  color: theme.colorScheme.outlineVariant.withValues(
                    alpha: 0.5,
                  ),
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Center(
              heightFactor: 1.0,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isCalculating ? null : _preCalculateAndOpen,
                        icon: const Icon(Icons.calculate),
                        label: Text(
                          l10n.calculateDays(_durationDays.toInt()),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _isCalculating ? null : _startLive,
                        icon: const Icon(Icons.play_arrow),
                        label: Text(
                          l10n.startLive,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _startLive() {
    final scenario = _buildScenario();
    ref.read(simulationProvider.notifier)
      ..loadScenario(scenario)
      ..start();
    Navigator.of(context).pushNamed('/simulation');
  }

  /// Runs the pre-calculation to completion, reporting progress, and only
  /// navigates once the timeline is ready.
  Future<void> _preCalculateAndOpen() async {
    if (_isCalculating) return;

    final l10n = AppLocalizations.of(context)!;
    final scenario = _buildScenario();
    final notifier = ref.read(simulationProvider.notifier);
    final days = _durationDays.toInt();

    setState(() {
      _isCalculating = true;
      _calcCancelled = false;
      _calcProgress = 0.0;
    });

    notifier.loadScenario(scenario);

    try {
      final completed = await notifier.preCalculateTimeline(
        days,
        onProgress: (progress) {
          if (mounted) setState(() => _calcProgress = progress);
        },
        shouldCancel: () => _calcCancelled,
      );
      if (!mounted || !completed) return;
      Navigator.of(context).pushNamed('/simulation');
    } catch (error, stack) {
      debugLog('Timeline pre-calculation failed: $error');
      debugPrintStack(stackTrace: stack);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.calculationFailed),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _isCalculating = false);
    }
  }

  Widget _buildCalculationOverlay(ThemeData theme, AppLocalizations l10n) {
    return Stack(
      children: [
        const ModalBarrier(dismissible: false, color: Colors.black54),
        Center(
          child: Card(
            margin: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(value: _calcProgress),
                    const SizedBox(height: 16),
                    Text(
                      l10n.preparingSimulation,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.simulationLengthDays(_durationDays.toInt()),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${(_calcProgress * 100).clamp(0, 100).round()} %',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => setState(() => _calcCancelled = true),
                      child: Text(l10n.cancelAction),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionCard(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildSliderRow(
    ThemeData theme, {
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(label, style: theme.textTheme.bodyMedium),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.6,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                valueText,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildCenteredTabList(List<Widget> children) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }

  Widget _buildParamTab(ThemeData theme, AppLocalizations l10n) {
    final maxWater = (_selectedPorosity - 0.02).clamp(0.1, 0.48);
    final parUmol = (_solarRadiation * 2.1).round();

    return _buildCenteredTabList([
      _buildSectionCard(
        theme,
        icon: Icons.description_outlined,
        title: l10n.scenarioNameLabel,
        children: [
          TextField(
            controller: _titleController,
            decoration: InputDecoration(
              labelText: l10n.scenarioNameLabel,
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => _title = v,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _descController,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: l10n.descriptionLabel,
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => _desc = v,
          ),
          const SizedBox(height: 12),
          _buildSliderRow(
            theme,
            label: l10n.simulationLengthDays(_durationDays.toInt()),
            valueText: '${_durationDays.toInt()} d',
            value: _durationDays,
            min: 1,
            max: 180,
            onChanged: _updateDuration,
          ),
        ],
      ),
      const SizedBox(height: 12),
      _buildSectionCard(
        theme,
        icon: Icons.layers_outlined,
        title: l10n.soilProfile,
        children: [
          Text(l10n.soilType, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'sand', label: Text(l10n.sand)),
                ButtonSegment(value: 'loam', label: Text(l10n.loam)),
                ButtonSegment(value: 'clay', label: Text(l10n.clay)),
              ],
              selected: {_soilType},
              onSelectionChanged: (v) => _updateSoilType(v.first),
            ),
          ),
          const SizedBox(height: 14),
          _buildSliderRow(
            theme,
            label: l10n.initialMoisture(
              (_initialWater * 100).toStringAsFixed(1),
            ),
            valueText: '${(_initialWater * 100).toStringAsFixed(1)} %',
            value: _initialWater,
            min: 0.05,
            max: maxWater,
            onChanged: (v) => setState(() => _initialWater = v),
          ),
          _buildSliderRow(
            theme,
            label: l10n.initialNitrate(_initialNitrate.toStringAsFixed(1)),
            valueText: '${_initialNitrate.toStringAsFixed(1)} mg/kg',
            value: _initialNitrate,
            min: 0.0,
            max: 50.0,
            onChanged: (v) => setState(() => _initialNitrate = v),
          ),
          _buildSliderRow(
            theme,
            label: l10n.phLabel,
            valueText: _initialPh.toStringAsFixed(1),
            value: _initialPh,
            min: 4.5,
            max: 8.5,
            onChanged: (v) => setState(() => _initialPh = v),
          ),
          _buildSliderRow(
            theme,
            label: l10n.organicCarbon,
            valueText: '${_initialOrganicCarbon.toStringAsFixed(1)} g/kg',
            value: _initialOrganicCarbon,
            min: 5.0,
            max: 60.0,
            onChanged: (v) => setState(() => _initialOrganicCarbon = v),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _buildSectionCard(
        theme,
        icon: Icons.wb_sunny_outlined,
        title: l10n.atmosphere,
        children: [
          _buildSliderRow(
            theme,
            label: l10n.solarRadiationTitle,
            valueText: '${_solarRadiation.round()} W/m² ($parUmol PAR)',
            value: _solarRadiation,
            min: 0.0,
            max: 1000.0,
            onChanged: (v) => setState(() => _solarRadiation = v),
          ),
          _buildSliderRow(
            theme,
            label: l10n.airTemperature,
            valueText: '${_airTempC.toStringAsFixed(1)} °C',
            value: _airTempC,
            min: 2.0,
            max: 38.0,
            onChanged: (v) => setState(() => _airTempC = v),
          ),
          _buildSliderRow(
            theme,
            label: l10n.precipitation,
            valueText: '${_precipitation.toStringAsFixed(1)} mm/h',
            value: _precipitation,
            min: 0.0,
            max: 60.0,
            onChanged: (v) => setState(() => _precipitation = v),
          ),
          _buildSliderRow(
            theme,
            label: l10n.relativeHumidity,
            valueText: '${(_relativeHumidity * 100).round()} %',
            value: _relativeHumidity,
            min: 0.20,
            max: 0.95,
            onChanged: (v) => setState(() => _relativeHumidity = v),
          ),
        ],
      ),
    ]);
  }

  Widget _buildCultivationTab(ThemeData theme, AppLocalizations l10n) {
    final unit = _eventAmountUnit(_eventType);
    return _buildCenteredTabList([
      _buildSectionCard(
        theme,
        icon: Icons.add_circle_outline,
        title: l10n.addEvent,
        children: [
          _buildSliderRow(
            theme,
            label: l10n.dayTimeLabel(_eventTime.toStringAsFixed(1)),
            valueText: l10n.dayPrefix(_eventTime.toStringAsFixed(1)),
            value: _eventTime,
            min: 0.0,
            max: _durationDays,
            onChanged: (v) => setState(() => _eventTime = v),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _eventType,
            items: [
              DropdownMenuItem(
                value: 'fertilize',
                child: Text(l10n.actionFertilize),
              ),
              DropdownMenuItem(value: 'till', child: Text(l10n.actionTill)),
              DropdownMenuItem(value: 'water', child: Text(l10n.actionWater)),
            ],
            onChanged: (v) => setState(() => _eventType = v!),
            decoration: InputDecoration(
              labelText: l10n.eventTypeLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          if (_eventType != 'till') ...[
            const SizedBox(height: 12),
            _buildSliderRow(
              theme,
              label: l10n.amountLabel(_eventAmount.toStringAsFixed(1)),
              valueText: '${_eventAmount.toStringAsFixed(1)} $unit',
              value: _eventAmount,
              min: 1.0,
              max: 100.0,
              onChanged: (v) => setState(() => _eventAmount = v),
            ),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: _addCultivationEvent,
              icon: const Icon(Icons.add),
              label: Text(l10n.addAction),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _buildSectionCard(
        theme,
        icon: Icons.event_note_outlined,
        title: '${l10n.cultivationPlan} (${_cultivationPlan.length})',
        children: _cultivationPlan.isEmpty
            ? [
                Text(
                  l10n.addEvent,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ]
            : _cultivationPlan.map((e) {
                final eUnit = _eventAmountUnit(e.type);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    e.type == 'fertilize'
                        ? Icons.bolt
                        : (e.type == 'till'
                            ? Icons.agriculture
                            : Icons.water_drop),
                    color: theme.colorScheme.primary,
                  ),
                  title: Text(
                    '${_localizedEventLabel(e.type, l10n)} · ${l10n.dayPrefix((e.executionTime / 86400).toStringAsFixed(1))}',
                  ),
                  subtitle: Text(
                    e.type == 'till'
                        ? l10n.fullField
                        : '${l10n.amountLabel(e.amount.toStringAsFixed(1))} $eUnit',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () =>
                        setState(() => _cultivationPlan.remove(e)),
                  ),
                );
              }).toList(),
      ),
    ]);
  }

  Widget _buildTutorialTab(ThemeData theme, AppLocalizations l10n) {
    return _buildCenteredTabList([
      _buildSectionCard(
        theme,
        icon: Icons.school_outlined,
        title: l10n.tutBuilderTitle,
        children: [
          _buildSliderRow(
            theme,
            label: l10n.dayTimeLabel(_tutTime.toStringAsFixed(1)),
            valueText: l10n.dayPrefix(_tutTime.toStringAsFixed(1)),
            value: _tutTime,
            min: 0.0,
            max: _durationDays,
            onChanged: (v) => setState(() => _tutTime = v),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _tutTarget,
            items: [
              DropdownMenuItem(value: 'leaf', child: Text(l10n.tutTargetLeaf)),
              DropdownMenuItem(value: 'stem', child: Text(l10n.stem)),
              DropdownMenuItem(
                value: 'apicalMeristem',
                child: Text(l10n.apicalMeristem),
              ),
              DropdownMenuItem(value: 'root', child: Text(l10n.tutTargetRoot)),
              DropdownMenuItem(
                value: 'rhizosphere',
                child: Text(l10n.tutTargetRhizosphere),
              ),
              DropdownMenuItem(value: 'microbe', child: Text(l10n.microbes)),
              DropdownMenuItem(
                value: 'soilStructure',
                child: Text(l10n.tutTargetSoil),
              ),
            ],
            onChanged: (v) => setState(() => _tutTarget = v!),
            decoration: InputDecoration(
              labelText: l10n.tutTargetLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tutTitleController,
            decoration: InputDecoration(
              labelText: l10n.tutTitleLabel,
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => _tutTitle = v,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tutDescController,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: l10n.tutDescLabel,
              border: const OutlineInputBorder(),
            ),
            onChanged: (v) => _tutDesc = v,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: _addTutorialStep,
              icon: const Icon(Icons.add_task),
              label: Text(l10n.addTutorialStepAction),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _buildSectionCard(
        theme,
        icon: Icons.checklist_rounded,
        title: '${l10n.tutorialBuilt} (${_tutorialSteps.length})',
        children: _tutorialSteps.isEmpty
            ? [
                Text(
                  l10n.tutBuilderTitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ]
            : _tutorialSteps.map((s) {
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.school,
                    color: theme.colorScheme.primary,
                  ),
                  title: Text(
                    '${s.title} · ${l10n.dayPrefix((s.triggerTime / 86400).toStringAsFixed(1))}',
                  ),
                  subtitle: Text(
                    '${_localizedTargetLabel(s.targetId, l10n)} — ${s.description}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () =>
                        setState(() => _tutorialSteps.remove(s)),
                  ),
                );
              }).toList(),
      ),
    ]);
  }
}
