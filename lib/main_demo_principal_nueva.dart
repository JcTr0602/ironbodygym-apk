/// DEMO DE DISEÑO — Principal NUEVA de Gestión (híbrido P1+P2).
///
/// Archivo EXCLUSIVO de la demo para capturas: no forma parte de
/// la app ni se integra a ninguna rama de entrega. Reproduce el
/// marco fijo de la casa (cabecera, Dock y barra de 4 pilares,
/// con las medidas de `ui/marco.dart`) y pinta el Mostrador con
/// la dirección híbrida adjudicada sobre las dos propuestas de
/// Gemini:
///
/// - Base P1 «Mosaico Bento»: dinero con cifra protagonista (con
///   la mitigación de Gemini: cifra ancha + dos monedas ⇒ el
///   mosaico se APILA en dos módulos a ancho completo), Buzón
///   con filete izquierdo de 3 dp en rejilla de 2 columnas con
///   todo visible, «Por Decidir» a ancho completo con los
///   arqueos arriba y «Par Operativo» siempre visible.
/// - De P2 «Mesa de Despacho»: alertas de clientes como TIRA
///   SEGMENTADA (una tarjeta, filetes verticales) con la fila de
///   WhatsApp debajo; «Tu mes» como tarjeta única en tabla de
///   2 filas con la cifra a la derecha; cierre «Todas las
///   secciones» CON el mapa de los 8 grupos impreso.
/// - Entrenador: «Mi Turno Hoy» en rejilla 2×2 de la P1 con la
///   mitigación de Gemini (flecha/elevación solo en celdas
///   pulsables; «Cobrado hoy» plano).
///
/// Datos inventados realistas, sin servidor ni sesión: la demo
/// no toca la red ni la base de datos. Panel de control de la
/// demo (rol/escenario/tema): pulsación larga sobre el icono de
/// sincronización de la cabecera. NO es parte del diseño.
library;

import 'package:flutter/material.dart';

import 'ui/diseno.dart';

void main() => runApp(const DemoPrincipalNuevaApp());

/// Formato de miles de la casa: punto (125.500).
String miles(int v) {
  final s = v.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
    buf.write(s[i]);
  }
  return buf.toString();
}

class DemoPrincipalNuevaApp extends StatefulWidget {
  const DemoPrincipalNuevaApp({super.key});

  @override
  State<DemoPrincipalNuevaApp> createState() =>
      _DemoPrincipalNuevaAppState();
}

class _DemoPrincipalNuevaAppState extends State<DemoPrincipalNuevaApp> {
  bool _esDueno = true;
  bool _cargado = true;
  bool _oscuro = true;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Iron Body Gym — Demo principal nueva',
      theme: AppTema.claro(),
      darkTheme: AppTema.oscuro(),
      themeMode: _oscuro ? ThemeMode.dark : ThemeMode.light,
      home: MostradorDemo(
        esDueno: _esDueno,
        cargado: _cargado,
        oscuro: _oscuro,
        onCambiar: (dueno, cargado, oscuro) => setState(() {
          _esDueno = dueno;
          _cargado = cargado;
          _oscuro = oscuro;
        }),
        onAlternarTema: () => setState(() => _oscuro = !_oscuro),
        onModoSol: () => setState(() => _oscuro = false),
      ),
    );
  }
}

/// El Mostrador de la demo: marco fijo + cuerpo nuevo.
class MostradorDemo extends StatefulWidget {
  final bool esDueno;
  final bool cargado;
  final bool oscuro;
  final void Function(bool dueno, bool cargado, bool oscuro) onCambiar;
  final VoidCallback onAlternarTema;
  final VoidCallback onModoSol;

  const MostradorDemo({
    super.key,
    required this.esDueno,
    required this.cargado,
    required this.oscuro,
    required this.onCambiar,
    required this.onAlternarTema,
    required this.onModoSol,
  });

  @override
  State<MostradorDemo> createState() => _MostradorDemoState();
}

class _MostradorDemoState extends State<MostradorDemo> {
  final _scroll = ScrollController();
  bool _plegada = false;
  bool _dockVisible = true;
  double _ultimoOffset = 0;

  // Personalización del día (B6/C8): bloques ocultables.
  bool _verFinanzas = true;
  bool _verBandeja = true;
  bool _verAlertas = true;

  // Contingencia C5 descartada (solo esa instancia).
  bool _avisoTurnoDescartado = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final o = _scroll.offset;
      final plegada = o > 48;
      var dock = _dockVisible;
      if (o <= 8) {
        dock = true;
      } else if (o > _ultimoOffset + 4) {
        dock = false;
      } else if (o < _ultimoOffset - 4) {
        dock = true;
      }
      _ultimoOffset = o;
      if (plegada != _plegada || dock != _dockVisible) {
        setState(() {
          _plegada = plegada;
          _dockVisible = dock;
        });
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _sinDestino() {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Demo de diseño: este destino no se abre aquí.'),
      duration: Duration(seconds: 1),
    ));
  }

  Future<void> _panelDemo() async {
    var dueno = widget.esDueno;
    var cargado = widget.cargado;
    var oscuro = widget.oscuro;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Panel de la demo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('No forma parte del diseño: sirve para '
                  'capturar los escenarios.'),
              const SizedBox(height: AppEspacio.lg),
              Text('Rol', style: AppTexto.etiqueta),
              const SizedBox(height: AppEspacio.sm),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Dueño')),
                  ButtonSegment(value: false, label: Text('Entrenador')),
                ],
                selected: {dueno},
                onSelectionChanged: (s) =>
                    setLocal(() => dueno = s.first),
              ),
              const SizedBox(height: AppEspacio.md),
              Text('Escenario', style: AppTexto.etiqueta),
              const SizedBox(height: AppEspacio.sm),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Día cargado')),
                  ButtonSegment(value: false, label: Text('Día en cero')),
                ],
                selected: {cargado},
                onSelectionChanged: (s) =>
                    setLocal(() => cargado = s.first),
              ),
              const SizedBox(height: AppEspacio.md),
              Text('Tema', style: AppTexto.etiqueta),
              const SizedBox(height: AppEspacio.sm),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Oscuro')),
                  ButtonSegment(value: false, label: Text('Claro')),
                ],
                selected: {oscuro},
                onSelectionChanged: (s) =>
                    setLocal(() => oscuro = s.first),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () {
                widget.onCambiar(dueno, cargado, oscuro);
                Navigator.of(ctx).pop();
              },
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _personalizar() async {
    var finanzas = _verFinanzas;
    var bandeja = _verBandeja;
    var alertas = _verAlertas;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Personalizar mi día'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: const Text('Dinero del día e informe'),
                value: finanzas,
                onChanged: (v) => setLocal(() => finanzas = v),
              ),
              SwitchListTile(
                title: const Text('Bandeja de WhatsApp'),
                value: bandeja,
                onChanged: (v) => setLocal(() => bandeja = v),
              ),
              SwitchListTile(
                title: const Text('Tira de alertas'),
                value: alertas,
                onChanged: (v) => setLocal(() => alertas = v),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () {
                setState(() {
                  _verFinanzas = finanzas;
                  _verBandeja = bandeja;
                  _verAlertas = alertas;
                });
                Navigator.of(ctx).pop();
              },
              child: const Text('Hecho'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cuerpo = widget.esDueno
        ? _cuerpoDueno(context)
        : _cuerpoEntrenador(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _CabeceraDemo(
              nombre: widget.esDueno ? 'Jc' : 'Gabriel',
              rol: widget.esDueno ? 'Dueño' : 'Entrenador',
              plegada: _plegada,
              conScroll: _plegada,
              onAccionPerfil: (accion) {
                if (accion == 'tema') widget.onAlternarTema();
                if (accion != 'tema') _sinDestino();
              },
              onActividad: _sinDestino,
              onLupa: _sinDestino,
              // El panel se abre con pulsación larga Y
              // también con un toque: en el emulador del
              // banco la pulsación larga inyectada por adb
              // no llega al GestureDetector (verificado en
              // la corrida de capturas); el panel no forma
              // parte del diseño, es la herramienta de
              // captura.
              onSyncTap: _panelDemo,
              onSyncLargo: _panelDemo,
              onSol: widget.onModoSol,
              solActivo: !widget.oscuro,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async =>
                    Future<void>.delayed(const Duration(milliseconds: 400)),
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(AppEspacio.md,
                      AppEspacio.sm, AppEspacio.md, AppEspacio.xl),
                  children: cuerpo,
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: _dockVisible
                ? _DockDemo(esDueno: widget.esDueno, onTap: _sinDestino)
                : const SizedBox(width: double.infinity),
          ),
          _BarraPilaresDemo(esDueno: widget.esDueno, onTap: _sinDestino),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------
  // CUERPOS
  // ---------------------------------------------------------------

  List<Widget> _cuerpoDueno(BuildContext context) {
    if (!widget.cargado) return _duenoCero(context);
    return [
      _lineaContexto(context,
          texto: 'domingo 22 de noviembre · Turno de mañana'),
      const SizedBox(height: AppEspacio.sm),
      _puertaFina(context),
      if (!_avisoTurnoDescartado) ...[
        const SizedBox(height: AppEspacio.md),
        _avisoTurnoSinReporte(context),
      ],
      if (_verFinanzas) ...[
        const SizedBox(height: AppEspacio.lg),
        _cabeceraZona('1 · EL DINERO DE HOY'),
        const SizedBox(height: AppEspacio.sm),
        // Mitigación de Gemini aplicada: la cifra de hoy es ancha
        // (125.500) y AMBAS celdas llevan CUP + USD ⇒ el mosaico
        // 62/38 se apila en dos módulos compactos a ancho
        // completo en vez de achicar la fuente.
        ModuloCobrado(onTap: _sinDestino),
        const SizedBox(height: AppEspacio.md),
        ModuloPorRecoger(onTap: _sinDestino),
      ],
      const SizedBox(height: AppEspacio.lg),
      BuzonDemo(onTap: _sinDestino),
      const SizedBox(height: AppEspacio.lg),
      _cabeceraZona('2 · REQUIERE TU ACCIÓN'),
      const SizedBox(height: AppEspacio.sm),
      PorDecidirDemo(onTap: _sinDestino),
      if (_verAlertas || _verBandeja) ...[
        const SizedBox(height: AppEspacio.md),
        TarjetaAlertasDemo(
            onTap: _sinDestino,
            verTira: _verAlertas,
            verBandeja: _verBandeja),
      ],
      const SizedBox(height: AppEspacio.lg),
      _parOperativo(context),
      if (_verFinanzas) ...[
        const SizedBox(height: AppEspacio.lg),
        _cabeceraZona('3 · TU MES'),
        const SizedBox(height: AppEspacio.sm),
        TuMesDemo(onTap: _sinDestino),
      ],
      const SizedBox(height: AppEspacio.lg),
      CierreSeccionesDemo(onTap: _sinDestino),
    ];
  }

  List<Widget> _duenoCero(BuildContext context) {
    return [
      _lineaContexto(context,
          texto: 'domingo 22 de noviembre · Turno de mañana'),
      const SizedBox(height: AppEspacio.sm),
      _puertaFina(context),
      const SizedBox(height: AppEspacio.md),
      // 1.39 (Hydrogen H-05, adjudicado): la tarjeta
      // «Mostrador al día» NO es pulsable — en la app
      // real no lleva onTap; aquí llevaba _sinDestino y
      // parecía una puerta.
      _TarjetaDemo(
        child: Row(
          children: [
            Icon(Icons.check_circle_rounded,
                color: AppColores.exitoTexto(context), size: 28),
            const SizedBox(width: AppEspacio.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Mostrador al día',
                      style: AppTexto.subtitulo),
                  Text('Sin cobros ni pendientes por ahora',
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.textoSecundario(context))),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppEspacio.lg),
      _parOperativo(context, turnoEstado: 'Sin abrir'),
      // 1.39 (Hydrogen H-05, adjudicado): la vista «Día
      // en cero» NO enseña «Tu mes» — con el mes en cero
      // la Zona 3 no existe (DES-PR-05 en la app real);
      // el TuMesDemo de cifras fijas (84 · 12.600) aquí
      // contradecía el propio estado cero de la vista.
      const SizedBox(height: AppEspacio.lg),
      CierreSeccionesDemo(onTap: _sinDestino),
    ];
  }

  List<Widget> _cuerpoEntrenador(BuildContext context) {
    if (!widget.cargado) return _entrenadorCero(context);
    return [
      _lineaContexto(context,
          texto: 'domingo 22 de noviembre · Turno de mañana'),
      if (_verAlertas) ...[
        const SizedBox(height: AppEspacio.md),
        _cabeceraZona('ATENCIÓN HOY'),
        const SizedBox(height: AppEspacio.sm),
        TarjetaAlertasDemo(
            onTap: _sinDestino, verTira: true, verBandeja: false),
      ],
      const SizedBox(height: AppEspacio.lg),
      BandaTurnosSinCerrar(onTap: _sinDestino),
      const SizedBox(height: AppEspacio.md),
      MiTurnoHoyDemo(onTap: _sinDestino),
      const SizedBox(height: AppEspacio.lg),
      _parOperativo(context, turnoEstado: 'Abierto'),
    ];
  }

  List<Widget> _entrenadorCero(BuildContext context) {
    return [
      _lineaContexto(context,
          texto: 'domingo 22 de noviembre · Turno de mañana'),
      const SizedBox(height: AppEspacio.md),
      // D3: estado cero honesto — tarjeta sobria con su botón
      // «Turnos de hoy» y la puerta de transferir debajo.
      _TarjetaDemo(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_rounded,
                    color: AppColores.exitoTexto(context), size: 28),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Text(
                      'Día en cero por ahora: sin cobros ni nada '
                      'por entregar hoy',
                      style: AppTexto.cuerpo),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonal(
                style: AppTema.estiloBotonTonal(context),
                onPressed: _sinDestino,
                child: const Text('Turnos de hoy'),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppEspacio.md),
      _filaTransferir(context),
    ];
  }

  // ---------------------------------------------------------------
  // PIEZAS COMUNES
  // ---------------------------------------------------------------

  Widget _lineaContexto(BuildContext context, {required String texto}) {
    return Row(
      children: [
        Expanded(
          child: Text(texto,
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
        ),
        Text('act. 14:43',
            style: AppTexto.metadato.copyWith(
                color: AppColores.textoSecundario(context))),
        IconButton(
          tooltip: 'Personalizar mi día',
          icon: const Icon(Icons.tune_rounded, size: 20),
          visualDensity: VisualDensity.compact,
          onPressed: _personalizar,
        ),
      ],
    );
  }

  Widget _puertaFina(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _sinDestino,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md, vertical: AppEspacio.sm + 2),
          decoration: BoxDecoration(
            border: Border.all(color: AppColores.borde(context)),
            borderRadius: BorderRadius.circular(AppRadio.md),
          ),
          child: Row(
            children: [
              const Icon(Icons.grid_view_rounded,
                  color: AppColores.naranja, size: 20),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text('Todas las secciones',
                    style: AppTexto.cuerpo
                        .copyWith(fontWeight: FontWeight.w600)),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: AppColores.textoSecundario(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cabeceraZona(String texto) {
    return Builder(
      builder: (context) => Text(texto,
          style: AppTexto.cabeceraPanel.copyWith(
              color: AppColores.textoSecundario(context))),
    );
  }

  /// C5: aviso ámbar descartable de turno de ayer sin reportar.
  Widget _avisoTurnoSinReporte(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: oscuro ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.alerta.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule_rounded,
              color: AppColores.alertaTexto(context), size: 20),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text('Un turno de ayer quedó sin reportar',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.alertaTexto(context))),
          ),
          TextButton(
            onPressed: _sinDestino,
            child: const Text('Mi Día'),
          ),
          IconButton(
            tooltip: 'Descartar este aviso',
            icon: const Icon(Icons.close_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            onPressed: () =>
                setState(() => _avisoTurnoDescartado = true),
          ),
        ],
      ),
    );
  }

  /// Par Operativo: Turnos de hoy | Datos para transferir.
  Widget _parOperativo(BuildContext context,
      {String turnoEstado = '1 abierto'}) {
    // IntrinsicHeight: Row con stretch dentro del
    // ListView (alto sin cota) — sin él revienta el
    // layout (cazado en el banco).
    return IntrinsicHeight(
        child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _TarjetaDemo(
            padding: const EdgeInsets.all(AppEspacio.md),
            onTap: _sinDestino,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.schedule_rounded,
                        color: AppColores.naranja, size: 20),
                    const Spacer(),
                    Icon(Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColores.textoSecundario(context)),
                  ],
                ),
                const SizedBox(height: AppEspacio.sm),
                Text('Turnos de hoy', style: AppTexto.subtitulo),
                Text(turnoEstado,
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSecundario(context))),
              ],
            ),
          ),
        ),
        const SizedBox(width: AppEspacio.md),
        Expanded(child: _celdaTransferir(context)),
      ],
    ));
  }

  Widget _celdaTransferir(BuildContext context) {
    return _TarjetaDemo(
      padding: const EdgeInsets.all(AppEspacio.md),
      onTap: _sinDestino,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_balance_rounded,
                  color: AppColores.naranja, size: 20),
              const Spacer(),
              Icon(Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColores.textoSecundario(context)),
            ],
          ),
          const SizedBox(height: AppEspacio.sm),
          Text('Datos para transferir', style: AppTexto.subtitulo),
          Text('BANDEC · BPA',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }

  /// La misma puerta como fila fina (día en cero del entrenador).
  Widget _filaTransferir(BuildContext context) {
    return _TarjetaDemo(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      onTap: _sinDestino,
      child: Row(
        children: [
          const Icon(Icons.account_balance_rounded,
              color: AppColores.naranja, size: 20),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text('Datos para transferir',
                style:
                    AppTexto.cuerpo.copyWith(fontWeight: FontWeight.w600)),
          ),
          Text('BANDEC · BPA',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
          Icon(Icons.chevron_right_rounded,
              color: AppColores.textoSecundario(context)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------
// TARJETA DE LA DEMO — espejo visual de la `Tarjeta` de la casa
// (mismo color de tema, borde, radio y sombra de nivel 1).
// ---------------------------------------------------------------
class _TarjetaDemo extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;

  const _TarjetaDemo({
    required this.child,
    this.padding = const EdgeInsets.all(AppEspacio.lg),
    this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final sombra = AppElevacion.sombra(context, 1);
    final caja = Container(
      decoration: BoxDecoration(
        color: color ??
            Theme.of(context).cardTheme.color ??
            AppColores.superficie(context),
        borderRadius: BorderRadius.circular(AppRadio.lg),
        border: Border.all(color: AppColores.borde(context)),
        boxShadow: sombra.isEmpty ? null : [sombra.first],
      ),
      child: Stack(
        children: [
          Material(
            type: MaterialType.transparency,
            child: Padding(padding: padding, child: child),
          ),
          if (oscuro)
            Positioned(
              top: 0,
              left: AppRadio.lg,
              right: AppRadio.lg,
              child: Container(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.07)),
            ),
        ],
      ),
    );
    if (onTap == null) return caja;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadio.lg),
      child: caja,
    );
  }
}

// ---------------------------------------------------------------
// ZONA 1 · EL DINERO DE HOY (apilado por la mitigación de Gemini)
// ---------------------------------------------------------------

/// Cobrado hoy: cifra protagonista en naranja, con la segunda
/// moneda en la línea inmediata y el desglose sin ceros debajo.
class ModuloCobrado extends StatelessWidget {
  final VoidCallback onTap;
  const ModuloCobrado({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _TarjetaDemo(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Cobrado hoy',
                  style: AppTexto.etiqueta.copyWith(
                      color: AppColores.textoSecundario(context))),
              const Spacer(),
              Icon(Icons.chevron_right_rounded,
                  size: 20,
                  color: AppColores.textoSecundario(context)),
            ],
          ),
          const SizedBox(height: AppEspacio.xs),
          Text('${miles(125500)} CUP',
              style: AppTexto.display
                  .copyWith(color: AppColores.naranja)),
          Text('+ 80 USD',
              style: AppTexto.metrica.copyWith(
                  color: AppColores.texto(context))),
          const SizedBox(height: AppEspacio.sm),
          Text('En mano ${miles(75500)} · En cuenta ${miles(50000)}',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.textoSecundario(context))),
        ],
      ),
    );
  }
}

/// Por recoger: tinte ámbar suave (rutina, nunca error, R20).
class ModuloPorRecoger extends StatelessWidget {
  final VoidCallback onTap;
  const ModuloPorRecoger({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return _TarjetaDemo(
      onTap: onTap,
      color: AppColores.alerta.withValues(alpha: oscuro ? 0.14 : 0.10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Por recoger',
                  style: AppTexto.etiqueta.copyWith(
                      color: AppColores.alertaTexto(context))),
              const Spacer(),
              Text('Ver entregas',
                  style: AppTexto.etiqueta.copyWith(
                      color: AppColores.alertaTexto(context))),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: AppColores.alertaTexto(context)),
            ],
          ),
          const SizedBox(height: AppEspacio.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${miles(12500)} CUP',
                  style: AppTexto.displayPequeno
                      .copyWith(color: AppColores.texto(context))),
              const SizedBox(width: AppEspacio.sm),
              Text('+ 20 USD',
                  style: AppTexto.subtitulo.copyWith(
                      color: AppColores.texto(context))),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------
// BUZÓN · POR RESPONDER (identidad propia: filete izquierdo 3 dp,
// rejilla de 2 columnas con TODO visible)
// ---------------------------------------------------------------
class BuzonDemo extends StatelessWidget {
  final VoidCallback onTap;
  const BuzonDemo({super.key, required this.onTap});

  static const _items = <(IconData, String, int)>[
    (Icons.shopping_bag_rounded, 'Reservas de suplementos', 3),
    (Icons.payments_outlined, 'Adelantos por responder', 2),
    (Icons.water_drop_rounded, 'Pomos por rellenar', 1),
    (Icons.account_balance_rounded, 'Transferencias por comprobar', 2),
  ];

  @override
  Widget build(BuildContext context) {
    final total = _items.fold<int>(0, (a, e) => a + e.$3);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadio.lg),
      child: Stack(
        children: [
          _TarjetaDemo(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('BUZÓN · POR RESPONDER',
                        style: AppTexto.cabeceraPanel.copyWith(
                            color:
                                AppColores.textoSecundario(context))),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.sm,
                          vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColores.naranja,
                        borderRadius: BorderRadius.circular(
                            AppRadio.circular),
                      ),
                      child: Text('$total',
                          style: AppTexto.etiqueta.copyWith(
                              color: AppColores.sobreMarca)),
                    ),
                  ],
                ),
                const SizedBox(height: AppEspacio.md),
                for (var f = 0; f < _items.length; f += 2) ...[
                  if (f > 0) const SizedBox(height: AppEspacio.sm),
                  // IntrinsicHeight: sin él, el Row con
                  // stretch dentro del ListView (alto sin
                  // cota) revienta el layout de la tarjeta
                  // (cazado en el banco del demo).
                  IntrinsicHeight(
                      child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _celda(context, _items[f])),
                      // El ítem impar se expande al 100 % del
                      // ancho (cero huecos, R4): sin compañero,
                      // la celda ocupa la fila entera.
                      if (f + 1 < _items.length) ...[
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                            child: _celda(context, _items[f + 1])),
                      ],
                    ],
                  )),
                ],
              ],
            ),
          ),
          // El filete de identidad del Buzón: 3 dp a la izquierda.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Container(width: 3, color: AppColores.naranja),
          ),
        ],
      ),
    );
  }

  Widget _celda(
      BuildContext context, (IconData, String, int) item) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest
          .withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(AppRadio.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(item.$1, size: 20, color: AppColores.naranja),
                  const Spacer(),
                  Text('${item.$3}', style: AppTexto.metrica),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              Text(item.$2,
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.texto(context))),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------
// POR DECIDIR (ancho completo; los arqueos arriba, con su botón
// «Liquidar Arqueo» en la propia fila)
// ---------------------------------------------------------------
class PorDecidirDemo extends StatelessWidget {
  final VoidCallback onTap;
  const PorDecidirDemo({super.key, required this.onTap});

  static const _filas = <(IconData, String, int)>[
    (Icons.sync_problem_rounded, 'Incidencias de sincronización', 2),
    (Icons.person_add_rounded, 'Solicitudes de inscripción', 1),
    (Icons.ac_unit_rounded, 'Congelaciones por decidir', 1),
    (Icons.emoji_events_rounded, 'Vales de premio por aprobar', 3),
    (Icons.local_offer_rounded, 'Alertas de catálogo', 2),
    // Decisión de Jc (2026-11-22): «Pomos por rellenar» y
    // «Adelantos por responder» viven SOLO en el Buzón; en
    // «Por Decidir» ya no aparecen (sin duplicidad).
    (Icons.groups_rounded, 'Reportes de Comunidad', 1),
  ];

  @override
  Widget build(BuildContext context) {
    return _TarjetaDemo(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _arqueo(context,
              nombre: 'Gabriel', cup: 8500, usd: 15, primero: true),
          _arqueo(context, nombre: 'Duany', cup: 4000, usd: 0),
          for (var i = 0; i < _filas.length; i++) ...[
            Divider(
                height: 1,
                thickness: 1,
                color: AppColores.bordeSutil(context)),
            _fila(context, _filas[i]),
          ],
        ],
      ),
    );
  }

  Widget _arqueo(BuildContext context,
      {required String nombre,
      required int cup,
      required int usd,
      bool primero = false}) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    final importe =
        usd > 0 ? '${miles(cup)} CUP + $usd USD' : '${miles(cup)} CUP';
    return Container(
      decoration: BoxDecoration(
        color:
            AppColores.alerta.withValues(alpha: oscuro ? 0.12 : 0.08),
        border: primero
            ? null
            : Border(
                top: BorderSide(
                    color: AppColores.bordeSutil(context))),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.lg, vertical: AppEspacio.md),
          child: Row(
            children: [
              Icon(Icons.payments_rounded,
                  size: 22, color: AppColores.alertaTexto(context)),
              const SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Efectivo de $nombre',
                        style: AppTexto.cuerpo
                            .copyWith(fontWeight: FontWeight.w600)),
                    Text(importe,
                        style: AppTexto.conTabulares(
                            AppTexto.secundario.copyWith(
                                color: AppColores.textoSecundario(
                                    context)))),
                  ],
                ),
              ),
              const SizedBox(width: AppEspacio.sm),
              FilledButton.tonal(
                style: AppTema.estiloBotonTonal(context),
                onPressed: onTap,
                child: const Text('Liquidar Arqueo'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fila(BuildContext context, (IconData, String, int) fila) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.lg, vertical: AppEspacio.md),
        child: Row(
          children: [
            Icon(fila.$1,
                size: 22, color: AppColores.textoSecundario(context)),
            const SizedBox(width: AppEspacio.md),
            Expanded(
              child: Text(fila.$2, style: AppTexto.cuerpo),
            ),
            Text('${fila.$3}', style: AppTexto.cifraFila),
            const SizedBox(width: AppEspacio.xs),
            Icon(Icons.chevron_right_rounded,
                size: 18,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------
// TIRA SEGMENTADA DE ALERTAS (de la P2) + fila de WhatsApp debajo.
// Una sola tarjeta dividida por filetes verticales.
// ---------------------------------------------------------------
class TarjetaAlertasDemo extends StatelessWidget {
  final VoidCallback onTap;
  final bool verTira;
  final bool verBandeja;

  const TarjetaAlertasDemo({
    super.key,
    required this.onTap,
    required this.verTira,
    required this.verBandeja,
  });

  @override
  Widget build(BuildContext context) {
    return _TarjetaDemo(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          if (verTira)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _segmento(context,
                      cifra: '4',
                      etiqueta: 'Vencen hoy',
                      color: AppColores.alertaTexto(context)),
                  _filete(context),
                  _segmento(context,
                      cifra: '7',
                      etiqueta: 'Atrasados',
                      color: AppColores.errorTexto(context)),
                  _filete(context),
                  _segmento(context,
                      cifra: '2',
                      etiqueta: 'Cumpleaños',
                      color: AppColores.infoTexto(context)),
                ],
              ),
            ),
          if (verTira && verBandeja)
            Divider(
                height: 1,
                thickness: 1,
                color: AppColores.bordeSutil(context)),
          if (verBandeja)
            InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.lg,
                    vertical: AppEspacio.md),
                child: Row(
                  children: [
                    const Icon(Icons.chat_bubble_rounded,
                        size: 22, color: AppColores.naranja),
                    const SizedBox(width: AppEspacio.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Bandeja de WhatsApp',
                              style: AppTexto.cuerpo.copyWith(
                                  fontWeight: FontWeight.w600)),
                          Text('Avisos de hoy',
                              style: AppTexto.secundario.copyWith(
                                  color: AppColores.textoSecundario(
                                      context))),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppEspacio.sm, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColores.alerta,
                        borderRadius: BorderRadius.circular(
                            AppRadio.circular),
                      ),
                      child: Text('5',
                          style: AppTexto.etiqueta.copyWith(
                              color: AppColores.carbon)),
                    ),
                    const SizedBox(width: AppEspacio.xs),
                    Icon(Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColores.textoSecundario(context)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filete(BuildContext context) {
    return Container(
        width: 1, color: AppColores.bordeSutil(context));
  }

  Widget _segmento(BuildContext context,
      {required String cifra,
      required String etiqueta,
      required Color color}) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.sm, vertical: AppEspacio.md),
          child: Column(
            children: [
              Text(cifra,
                  style: AppTexto.displayPequeno.copyWith(color: color)),
              const SizedBox(height: 2),
              Text(etiqueta,
                  style: AppTexto.etiqueta.copyWith(
                      color: AppColores.texto(context)),
                  textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------
// TU MES (de la P2): tarjeta única en tabla de 2 filas, cifra a
// la derecha.
// ---------------------------------------------------------------
class TuMesDemo extends StatelessWidget {
  final VoidCallback onTap;
  const TuMesDemo({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _TarjetaDemo(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _fila(
            context,
            titulo: 'Pagaron el mes',
            sub: '68 % de 124 activos',
            cifra: '84',
            // 1.39 (Hydrogen H-15, adjudicado): la onda
            // se recorta con el radio de su posición,
            // como en la principal real.
            radio: const BorderRadius.only(
                topLeft: Radius.circular(AppRadio.lg),
                topRight: Radius.circular(AppRadio.lg)),
          ),
          Divider(
              height: 1,
              thickness: 1,
              color: AppColores.bordeSutil(context)),
          _fila(
            context,
            titulo: 'Pago de entrenadores',
            sub: 'Estimado del mes',
            cifra: '${miles(12600)} CUP',
            radio: const BorderRadius.only(
                bottomLeft: Radius.circular(AppRadio.lg),
                bottomRight: Radius.circular(AppRadio.lg)),
          ),
        ],
      ),
    );
  }

  Widget _fila(BuildContext context,
      {required String titulo,
      required String sub,
      required String cifra,
      required BorderRadius radio}) {
    return InkWell(
      onTap: onTap,
      borderRadius: radio,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.lg, vertical: AppEspacio.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titulo, style: AppTexto.subtitulo),
                  Text(sub,
                      style: AppTexto.secundario.copyWith(
                          color:
                              AppColores.textoSecundario(context))),
                ],
              ),
            ),
            Text(cifra,
                style: AppTexto.displayPequeno
                    .copyWith(color: AppColores.naranja)),
            const SizedBox(width: AppEspacio.xs),
            Icon(Icons.chevron_right_rounded,
                size: 18,
                color: AppColores.textoSecundario(context)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------
// CIERRE «TODAS LAS SECCIONES» con el mapa de los 8 grupos (P2).
// ---------------------------------------------------------------
class CierreSeccionesDemo extends StatelessWidget {
  final VoidCallback onTap;
  const CierreSeccionesDemo({super.key, required this.onTap});

  static const _grupos = <(String, int)>[
    ('Caja y dinero', 14),
    ('Clientes e invitados', 11),
    ('Comunicación', 5),
    ('Equipo y turnos', 5),
    ('Tienda', 8),
    ('Contenido', 3),
    ('Precios', 5),
    ('Configuración y sistema', 21),
  ];

  @override
  Widget build(BuildContext context) {
    return _TarjetaDemo(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.grid_view_rounded,
                  color: AppColores.naranja, size: 22),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: Text('Todas las secciones',
                    style: AppTexto.titulo),
              ),
              Text('72 funciones',
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.textoSecundario(context))),
              Icon(Icons.chevron_right_rounded,
                  color: AppColores.textoSecundario(context)),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _columna(context, _grupos.sublist(0, 4))),
              const SizedBox(width: AppEspacio.md),
              Expanded(child: _columna(context, _grupos.sublist(4))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _columna(BuildContext context, List<(String, int)> grupos) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in grupos)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.xs),
            child: Row(
              children: [
                Expanded(
                  child: Text(g.$1,
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(context))),
                ),
                Text('${g.$2}',
                    style: AppTexto.conTabulares(AppTexto.metadato
                        .copyWith(fontWeight: FontWeight.w700))),
              ],
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------
// ENTRENADOR · Banda de turnos sin cerrar (ámbar suave, encima de
// «Mi Turno Hoy»)
// ---------------------------------------------------------------
class BandaTurnosSinCerrar extends StatelessWidget {
  final VoidCallback onTap;
  const BandaTurnosSinCerrar({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      decoration: BoxDecoration(
        color: AppColores.alerta.withValues(alpha: oscuro ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(AppRadio.md),
        border: Border.all(
            color: AppColores.alerta.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule_rounded,
              color: AppColores.alertaTexto(context), size: 20),
          const SizedBox(width: AppEspacio.sm),
          Expanded(
            child: Text('1 turno sin cerrar',
                style: AppTexto.cuerpo.copyWith(
                    color: AppColores.alertaTexto(context),
                    fontWeight: FontWeight.w600)),
          ),
          FilledButton.tonal(
            style: AppTema.estiloBotonTonal(context),
            onPressed: onTap,
            child: const Text('Resolver'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------
// ENTRENADOR · «Mi Turno Hoy» en rejilla 2×2 (P1) con la
// mitigación de Gemini: flecha/elevación SOLO en celdas
// pulsables; «Cobrado hoy» plano, sin flecha.
// ---------------------------------------------------------------
class MiTurnoHoyDemo extends StatelessWidget {
  final VoidCallback onTap;
  const MiTurnoHoyDemo({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _TarjetaDemo(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          // Cabecera: título + chip de estado (→ Mi Turno) y el
          // botón de acción del turno.
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                  AppEspacio.md, AppEspacio.md, AppEspacio.sm),
              child: Row(
                children: [
                  Text('Mi Turno Hoy', style: AppTexto.titulo),
                  const SizedBox(width: AppEspacio.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.sm, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColores.exitoFondo,
                      borderRadius:
                          BorderRadius.circular(AppRadio.circular),
                    ),
                    child: Text('Abierto',
                        style: AppTexto.etiqueta
                            .copyWith(color: Colors.white)),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: onTap,
                    child: const Text('Cerrar turno'),
                  ),
                ],
              ),
            ),
          ),
          Divider(
              height: 1,
              thickness: 1,
              color: AppColores.bordeSutil(context)),
          // Rejilla 2×2.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _celdaCobrado(context)),
                Container(
                    width: 1, color: AppColores.bordeSutil(context)),
                Expanded(child: _celdaEntregar(context)),
              ],
            ),
          ),
          Divider(
              height: 1,
              thickness: 1,
              color: AppColores.bordeSutil(context)),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _celdaDato(
                    context,
                    etiqueta: 'Pagaron el mes',
                    cifra: '84',
                  ),
                ),
                Container(
                    width: 1, color: AppColores.bordeSutil(context)),
                Expanded(
                  child: _celdaDato(
                    context,
                    etiqueta: 'Mi base del mes (×150)',
                    cifra: '${miles(12600)} CUP',
                  ),
                ),
              ],
            ),
          ),
          // Pie condicional: «Mi nómina» (tiene el permiso).
          Padding(
            padding: const EdgeInsets.all(AppEspacio.md),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                style: AppTema.estiloBotonTonal(context),
                onPressed: onTap,
                icon: const Icon(Icons.receipt_long_rounded, size: 19),
                label: const Text('Mi nómina'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// «Cobrado hoy»: DATO plano — sin flecha, sin tinta, sin
  /// elevación (mitigación de Gemini).
  Widget _celdaCobrado(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppEspacio.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cobrado hoy',
              style: AppTexto.etiqueta.copyWith(
                  color: AppColores.textoSecundario(context))),
          const SizedBox(height: AppEspacio.xs),
          Text('${miles(18500)} CUP',
              style: AppTexto.metrica
                  .copyWith(color: AppColores.naranja)),
        ],
      ),
    );
  }

  /// «A entregar»: pulsable — tinte ámbar suave, flecha y un
  /// punto de elevación sobre la rejilla.
  Widget _celdaEntregar(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.all(AppEspacio.sm),
      child: Material(
        color: AppColores.alerta.withValues(alpha: oscuro ? 0.16 : 0.12),
        elevation: 1,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadio.md),
          child: Padding(
            padding: const EdgeInsets.all(AppEspacio.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('A entregar',
                        style: AppTexto.etiqueta.copyWith(
                            color: AppColores.alertaTexto(context))),
                    const Spacer(),
                    Icon(Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColores.alertaTexto(context)),
                  ],
                ),
                const SizedBox(height: AppEspacio.xs),
                Text('${miles(6500)} CUP',
                    style: AppTexto.metrica
                        .copyWith(color: AppColores.texto(context))),
                Text('+ 10 USD',
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSecundario(context))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Celda pulsable de la fila inferior: con flecha discreta.
  Widget _celdaDato(BuildContext context,
      {required String etiqueta, required String cifra}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(etiqueta,
                      style: AppTexto.etiqueta.copyWith(
                          color: AppColores.textoSecundario(context))),
                ),
                Icon(Icons.chevron_right_rounded,
                    size: 18,
                    color: AppColores.textoSecundario(context)),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            Text(cifra, style: AppTexto.metrica),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------
// MARCO FIJO — réplicas visuales de la casa (medidas de
// `ui/marco.dart`: CabeceraMarco, DockMostrador, BarraPilares).
// El marco NO se rediseña (R3).
// ---------------------------------------------------------------
class _CabeceraDemo extends StatelessWidget {
  final String nombre;
  final String rol;
  final bool plegada;
  final bool conScroll;
  final void Function(String accion) onAccionPerfil;
  final VoidCallback onActividad;
  final VoidCallback onLupa;
  final VoidCallback onSyncTap;
  final VoidCallback onSyncLargo;
  final VoidCallback onSol;
  final bool solActivo;

  const _CabeceraDemo({
    required this.nombre,
    required this.rol,
    required this.plegada,
    required this.conScroll,
    required this.onAccionPerfil,
    required this.onActividad,
    required this.onLupa,
    required this.onSyncTap,
    required this.onSyncLargo,
    required this.onSol,
    required this.solActivo,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: conScroll ? 4 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.xs),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: PopupMenuButton<String>(
                  tooltip: 'Mi perfil',
                  onSelected: onAccionPerfil,
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      enabled: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(nombre,
                              style: AppTexto.cuerpo.copyWith(
                                  fontWeight: FontWeight.w700)),
                          Text(rol, style: AppTexto.secundario),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                        value: 'perfil',
                        child: Text('Mi perfil y ajustes')),
                    const PopupMenuItem(
                        value: 'auditoria', child: Text('Auditoría')),
                    const PopupMenuItem(
                        value: 'respaldo', child: Text('Respaldo')),
                    const PopupMenuItem(
                        value: 'diagnostico',
                        child: Text('Diagnóstico')),
                    const PopupMenuItem(
                        value: 'ayuda', child: Text('Ayuda')),
                    const PopupMenuItem(
                        value: 'tema',
                        child: Text('Tema claro/oscuro')),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                        value: 'salir', child: Text('Cerrar sesión')),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: AppColores.naranja,
                          child: Text(
                            nombre.trim()[0].toUpperCase(),
                            style: const TextStyle(
                                color: AppColores.sobreMarca,
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!plegada) ...[
                          const SizedBox(width: AppEspacio.sm),
                          ConstrainedBox(
                            constraints:
                                const BoxConstraints(maxWidth: 130),
                            child: Text(
                              nombre,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTexto.cuerpo
                                  .copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: AppEspacio.xs),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Actividad reciente',
              icon: const Icon(Icons.history_rounded),
              onPressed: onActividad,
            ),
            IconButton(
              tooltip: 'Buscar en el gym',
              icon: const Icon(Icons.search_rounded),
              onPressed: onLupa,
            ),
            GestureDetector(
              onLongPress: onSyncLargo,
              child: IconButton(
                tooltip: 'Sincronización al día',
                icon: Icon(Icons.cloud_done_rounded,
                    color: AppColores.exitoTexto(context)),
                onPressed: onSyncTap,
              ),
            ),
            IconButton(
              tooltip: solActivo
                  ? 'Apagar el Modo Sol'
                  : 'Modo Sol (pantalla clara)',
              icon: Icon(
                solActivo
                    ? Icons.wb_sunny_rounded
                    : Icons.wb_sunny_outlined,
                color: solActivo ? AppColores.ambarTierra : null,
              ),
              onPressed: onSol,
            ),
          ],
        ),
      ),
    );
  }
}

class _DockDemo extends StatelessWidget {
  final bool esDueno;
  final VoidCallback onTap;
  const _DockDemo({required this.esDueno, required this.onTap});

  Widget _accion(BuildContext context, IconData icono, String texto,
      {bool esCobrar = false, int flex = 1}) {
    return Expanded(
      flex: flex,
      child: Material(
        color: esCobrar
            ? AppColores.naranja
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadio.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadio.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                vertical: AppEspacio.sm, horizontal: AppEspacio.xs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icono,
                    size: 22,
                    color: esCobrar ? AppColores.sobreMarca : null),
                const SizedBox(height: 2),
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(
                      AppTexto.etiqueta.fontSize! *
                          (AppTexto.etiqueta.height ?? 1)),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      texto,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: AppTexto.etiqueta.copyWith(
                        color: esCobrar ? AppColores.sobreMarca : null,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _accion(context, Icons.payments_rounded, 'Cobrar',
                esCobrar: true, flex: esDueno ? 5 : 1),
            const SizedBox(width: AppEspacio.xs),
            _accion(context, Icons.science_rounded, 'Servicio',
                flex: esDueno ? 6 : 1),
            const SizedBox(width: AppEspacio.xs),
            _accion(context, Icons.today_rounded, 'Pase',
                flex: esDueno ? 4 : 1),
            const SizedBox(width: AppEspacio.xs),
            _accion(context, Icons.person_add_rounded, 'Inscribir',
                flex: esDueno ? 6 : 1),
            if (esDueno) ...[
              const SizedBox(width: AppEspacio.xs),
              _accion(context, Icons.medication_rounded, 'Suplemento',
                  flex: 8),
              const SizedBox(width: AppEspacio.xs),
              _accion(context, Icons.money_off_rounded, 'Gasto',
                  flex: 4),
            ],
          ],
        ),
      ),
    );
  }
}

class _BarraPilaresDemo extends StatelessWidget {
  final bool esDueno;
  final VoidCallback onTap;
  const _BarraPilaresDemo({required this.esDueno, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final destinos = <(IconData, IconData, String)>[
      (Icons.storefront_outlined, Icons.storefront_rounded, 'Mostrador'),
      (Icons.people_outline_rounded, Icons.people_rounded, 'Clientes'),
      (Icons.science_outlined, Icons.science_rounded, 'Tienda'),
      (
        esDueno
            ? Icons.business_center_outlined
            : Icons.account_balance_wallet_outlined,
        esDueno
            ? Icons.business_center_rounded
            : Icons.account_balance_wallet_rounded,
        esDueno ? 'Negocio' : 'Mi Caja',
      ),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.xs, AppEspacio.md, AppEspacio.sm),
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          decoration: BoxDecoration(
            color: AppColores.grafitoTactico,
            borderRadius: BorderRadius.circular(AppRadio.xl),
            boxShadow: const [
              BoxShadow(
                color: AppColores.sombraBarra,
                blurRadius: 18,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: AppRadio.xl,
                right: AppRadio.xl,
                child: Container(
                  height: 1,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: [
                      Colors.transparent,
                      AppColores.luzBarra,
                      Colors.transparent,
                    ]),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < destinos.length; i++)
                    Expanded(
                      child: _destino(
                        context,
                        icono: destinos[i].$1,
                        iconoActivo: destinos[i].$2,
                        etiqueta: destinos[i].$3,
                        activo: i == 0,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _destino(BuildContext context,
      {required IconData icono,
      required IconData iconoActivo,
      required String etiqueta,
      required bool activo}) {
    final color =
        activo ? AppColores.sobreMarca : AppColores.fantasmaBarra;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadio.xl),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.xs, vertical: AppEspacio.sm),
        child: Container(
          decoration: BoxDecoration(
            color: activo ? AppColores.naranja : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadio.lg),
          ),
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.sm, vertical: AppEspacio.xs),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(activo ? iconoActivo : icono, color: color, size: 24),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  etiqueta,
                  style: AppTexto.etiqueta.copyWith(
                    color: color,
                    fontWeight:
                        activo ? FontWeight.w700 : FontWeight.w600,
                  ),
                  maxLines: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
