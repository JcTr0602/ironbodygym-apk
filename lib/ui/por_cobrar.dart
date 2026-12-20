/// 1.25 T74: «Por cobrar» — UNA pantalla para todo el
/// dinero que está en la calle: pestañas Vencidos /
/// Fiados y un héroe con el TOTAL combinado arriba.
/// Cada pestaña es la pantalla de siempre incrustada
/// (sus grupos por antigüedad y sus acciones no
/// cambian); el héroe suma lo que cada una reporta.
library;

import 'package:flutter/material.dart';

import '../carga_honesta.dart';
import '../clientes_cli.dart';
import '../negocio.dart' show fmtMonto, fmtMontoConMoneda;
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'cuentas_cobrar.dart';
import 'cuentas_por_cobrar.dart';
import 'diseno.dart';
import 'widgets.dart';

/// 1.48 (F3B-35, PURO, testeable): qué cubetas del
/// desglose del héroe son BOTÓN. La regla adjudicada es
/// cerrada: cubeta con importe verificado (cargada y sin
/// fallo) = botón que abre su pestaña; cubeta en cero,
/// cargando o en fallo NUNCA es botón — su texto sigue
/// como texto, como hasta ahora. Fiados tiene importe si
/// suma en CUP o en USD.
({bool vencidos, bool fiados}) cubetasTocablesPorCobrar({
  required double? vencidos,
  required bool vencidosFallo,
  required double? fiadosCup,
  required double? fiadosUsd,
  required bool fiadosFallo,
}) =>
    (
      vencidos: !vencidosFallo && (vencidos ?? 0) > 0,
      fiados: !fiadosFallo &&
          fiadosCup != null &&
          (fiadosCup > 0 || (fiadosUsd ?? 0) > 0),
    );

class PorCobrarScreen extends StatefulWidget {
  /// Pestaña inicial: 0 = Vencidos, 1 = Fiados.
  final int pestanaInicial;

  const PorCobrarScreen({super.key, this.pestanaInicial = 0});

  @override
  State<PorCobrarScreen> createState() => _PorCobrarScreenState();
}

class _PorCobrarScreenState extends State<PorCobrarScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  // 1.48 (F3B-35): las listas de las pestañas, para
  // llevarlas a su inicio desde las cubetas del héroe.
  final ScrollController _scrollVencidos = ScrollController();
  final ScrollController _scrollFiados = ScrollController();
  double? _totalVencidos;
  double? _fiadosCup;
  double? _fiadosUsd;
  // 1.37 (137-10): la pestaña de fiados no pudo cargar —
  // el héroe lo dice en vez de dejar la cifra anterior.
  bool _fiadosFallo = false;
  // 1.39 G-A-20: lo mismo para la pestaña de vencidos
  // (antes su fallo ni siquiera existía como estado).
  bool _vencidosFallo = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
        length: 2, vsync: this, initialIndex: widget.pestanaInicial);
  }

  @override
  void didUpdateWidget(PorCobrarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 1.36 H-C2 (136-678): un cambio posterior de la
    // pestaña inicial sí mueve la pestaña.
    if (widget.pestanaInicial != oldWidget.pestanaInicial &&
        widget.pestanaInicial >= 0 &&
        widget.pestanaInicial < _tabs.length &&
        _tabs.index != widget.pestanaInicial) {
      _tabs.animateTo(widget.pestanaInicial);
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _scrollVencidos.dispose();
    _scrollFiados.dispose();
    super.dispose();
  }

  /// 1.48 (F3B-35): la cubeta tocada activa SU pestaña
  /// (la ya existente, sin navegación nueva) y lleva su
  /// lista a su inicio. La lista de la pestaña destino
  /// puede montar un frame después del cambio: se
  /// intenta en dos frames seguidos y, si la lista ya
  /// está arriba, no se anima nada.
  void _irACubeta(int indice, ScrollController control) {
    _tabs.animateTo(indice);
    void llevarAlInicio() {
      if (!mounted) return;
      if (control.hasClients && control.offset > 0) {
        control.animateTo(0,
            duration: AppMovimiento.resuelta(context, AppMovimiento.media),
            curve: AppMovimiento.curvaSuave);
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      llevarAlInicio();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => llevarAlInicio());
    });
  }

  /// 1.48 (F3B-35): un botón de cubeta del héroe — 48 dp
  /// de alto mínimo, la cifra de su cubeta como etiqueta.
  Widget _botonCubeta(String llave, String texto, VoidCallback onTap) {
    return TextButton(
      key: ValueKey(llave),
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: AppEspacio.sm),
        foregroundColor: AppColores.textoSobreOscuro,
      ),
      child: Text(
        texto,
        style: AppTexto.minuscula.copyWith(
            color: AppColores.textoSobreOscuro,
            fontWeight: FontWeight.w700),
      ),
    );
  }

  /// 1.48 (F3B-35): el desglose del héroe. Sin ninguna
  /// cubeta tocable (cargando, fallo o todo en cero) es
  /// EXACTAMENTE el texto de siempre; con alguna tocable,
  /// esa cubeta es botón y la que no lo es (fallo o aún
  /// cargando) sigue como texto — la cubeta en cero no se
  /// pinta, como mandó F2G-25. Si Fiados solo suma en USD,
  /// el importe del botón es el USD y la línea «Fiados en
  /// USD» no se duplica debajo.
  List<Widget> _desgloseHeroe() {
    final estilo = AppTexto.minuscula
        .copyWith(color: AppColores.textoSobreOscuroSuave);
    String segVencidos() =>
        'Vencidos ${_vencidosFallo ? 'no se pudo cargar' : _totalVencidos == null ? '…' : fmtMontoConMoneda(_totalVencidos!, 'CUP')}';
    String segFiados() =>
        'Fiados ${_fiadosFallo ? 'no se pudo cargar' : _fiadosCup == null ? '…' : fmtMontoConMoneda(_fiadosCup!, 'CUP')}';
    final toc = cubetasTocablesPorCobrar(
      vencidos: _totalVencidos,
      vencidosFallo: _vencidosFallo,
      fiadosCup: _fiadosCup,
      fiadosUsd: _fiadosUsd,
      fiadosFallo: _fiadosFallo,
    );
    final lineaUsd = !_fiadosFallo && (_fiadosUsd ?? 0) > 0
        ? Text(
            'Fiados en USD: ${fmtMontoConMoneda(_fiadosUsd!, 'USD')}',
            style: estilo)
        : null;
    if (!toc.vencidos && !toc.fiados) {
      return [
        if (_vencidosFallo ||
            _fiadosFallo ||
            _totalVencidos == null ||
            _fiadosCup == null ||
            (_totalVencidos! > 0 && _fiadosCup! > 0))
          Text('${segVencidos()} · ${segFiados()}', style: estilo)
        else if (_totalVencidos! > 0 || _fiadosCup! > 0)
          Text(_totalVencidos! > 0 ? segVencidos() : segFiados(),
              style: estilo),
        if (lineaUsd != null) lineaUsd,
      ];
    }
    final fiadosSoloUsd =
        (_fiadosCup ?? 0) <= 0 && (_fiadosUsd ?? 0) > 0;
    final botones = <Widget>[];
    final restos = <String>[];
    if (toc.vencidos) {
      botones.add(_botonCubeta('cubeta-vencidos', segVencidos(),
          () => _irACubeta(0, _scrollVencidos)));
    } else if (_vencidosFallo || _totalVencidos == null) {
      restos.add(segVencidos());
    }
    if (toc.fiados) {
      botones.add(_botonCubeta(
          'cubeta-fiados',
          fiadosSoloUsd
              ? 'Fiados ${fmtMontoConMoneda(_fiadosUsd!, 'USD')}'
              : segFiados(),
          () => _irACubeta(1, _scrollFiados)));
    } else if (_fiadosFallo || _fiadosCup == null) {
      restos.add(segFiados());
    }
    return [
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppEspacio.xs,
        children: botones,
      ),
      if (restos.isNotEmpty) Text(restos.join(' · '), style: estilo),
      // 20×20 T2 · S06-117: la línea USD solo se suprime
      // si el importe ya va EN el botón de Fiados (tocable
      // y solo-USD); si Fiados no es botón (CUP aún sin
      // leer), suprimirla dejaba el USD verificado
      // invisible.
      if (lineaUsd != null && !(fiadosSoloUsd && toc.fiados)) lineaUsd,
    ];
  }

  @override
  Widget build(BuildContext context) {
    // P-GES-43: el héroe suma SOLO con las dos cubetas
    // (Vencidos/Fiados) verificadas y sin fallo: una cubeta en
    // error nunca se funde como cero en el total.
    final combinadoCup = totalPorCobrarSiCompleto([
      CubetaPorCobrar(
          'Vencidos',
          _vencidosFallo
              ? EstadoFuente<double>.error('fallo',
                  ocurridoEn: ahoraHabana())
              : _totalVencidos == null
                  ? EstadoFuente<double>.cargando()
                  : EstadoFuente<double>.datos(_totalVencidos!,
                      verificadoEn: ahoraHabana())),
      CubetaPorCobrar(
          'Fiados',
          _fiadosFallo
              ? EstadoFuente<double>.error('fallo',
                  ocurridoEn: ahoraHabana())
              : _fiadosCup == null
                  ? EstadoFuente<double>.cargando()
                  : EstadoFuente<double>.datos(_fiadosCup!,
                      verificadoEn: ahoraHabana())),
    ]);
    final cargando = combinadoCup == null;
    return Scaffold(
      appBar: appBarIron(
        'Por cobrar',
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: 'Vencidos'),
              Tab(text: 'Fiados'),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          const SyncBanner(compact: true),
          // El héroe combinado: todo el dinero en la
          // calle, de un vistazo.
          // 1.38 (DES-NE-03): con TODO en cero el héroe NO
          // se pinta — una tarjeta carbón sólida con «0 CUP»
          // es un cartel gigante para un estado vacío y roba
          // el protagonismo a las pestañas (reglas de Jc:
          // bloques de dinero en cero fuera; nada invasivo).
          // Es el mismo criterio que «Pendiente a recoger»
          // ya aplica a su tarjeta total. Cargando sí se
          // pinta (es el esqueleto de la cifra que viene).
          // F2G-25: el héroe no nace/muere desplazando las
          // pestañas — en cero, el mismo hueco confirma
          // «Nada por cobrar».
          if (!cargando && (combinadoCup ?? 0) <= 0 && (_fiadosUsd ?? 0) <= 0)
          Padding(
            padding: const EdgeInsets.all(AppEspacio.md),
            child: Tarjeta(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle_rounded,
                      size: 18, color: AppColores.exitoTexto(context)),
                  const SizedBox(width: AppEspacio.sm),
                  Text('Nada por cobrar',
                      style: AppTexto.subtitulo.copyWith(
                          color: AppColores.exitoTexto(context))),
                ],
              ),
            ),
          )
          else if (cargando || combinadoCup! > 0 || (_fiadosUsd ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.all(AppEspacio.md),
            child: Tarjeta(
              color: AppColores.carbon,
              child: Column(
                children: [
                  Text(
                    // F2G-25 (128-06): un solo nombre para el
                    // concepto — el de la pantalla.
                    'Por cobrar',
                    // 1.36 H-C2 (136-678): texto sobre carbón
                    // con el token de la casa, no white70 fijo.
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSobreOscuroSuave),
                  ),
                  // SL-5B G04-12: la cifra se asienta con
                  // MontoAnimado (la pieza de la casa), no
                  // salta de «…» a la cifra en un Text crudo.
                  // F2G-25 (128-01): si solo hay USD, el héroe
                  // manda en USD — nunca un «0 CUP» gigante con
                  // el dinero real en letra pequeña.
                  MontoAnimado(
                    valor: cargando
                        ? 0
                        : (combinadoCup ?? 0) > 0
                            ? combinadoCup!
                            : (_fiadosUsd ?? 0),
                    // 1.36 (136-309/318): cifra y moneda con
                    // espacio duro (fmtMontoConMoneda).
                    // 1.36 H-C2 (136-678): SOLO el CUP se
                    // anima; el USD va en su línea secundaria
                    // fija (antes viajaba dentro del formato
                    // animado y parpadeaba con cada paso).
                    formato: (v) => cargando
                        ? '…'
                        : fmtMontoConMoneda(
                            v,
                            (combinadoCup ?? 0) > 0 ? 'CUP' : 'USD'),
                    style: AppTexto.display
                        .copyWith(color: AppColores.naranja),
                  ),
                  // F2G-25 (128-02): con ambas cubetas
                  // cargadas, el desglose no pinta la que
                  // está en cero.
                  // 1.48 (F3B-35): el desglose se compone
                  // en [_desgloseHeroe] — cada cubeta con
                  // importe es botón de 48 dp a su pestaña.
                  ..._desgloseHeroe(),
                ],
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                CuentasCobrarScreen(
                  incrustada: true,
                  controladorLista: _scrollVencidos,
                  onTotalCup: (t) {
                    if (mounted) {
                      setState(() => _totalVencidos = t);
                    }
                  },
                  onFalloCarga: (fallo) {
                    if (mounted) {
                      setState(() {
                        _vencidosFallo = fallo;
                        // G-A-20 (espejo de ARGON-137 B5 en
                        // fiados): con el fallo, la cifra
                        // anterior NO se queda en el héroe.
                        if (fallo) _totalVencidos = null;
                      });
                    }
                  },
                ),
                CuentasPorCobrarScreen(
                  incrustada: true,
                  controladorLista: _scrollFiados,
                  onTotales: (t) {
                    if (mounted) {
                      setState(() {
                        _fiadosCup = t.cup;
                        _fiadosUsd = t.usd;
                        _fiadosFallo = false;
                      });
                    }
                  },
                  onFalloCarga: () {
                    if (mounted) {
                      setState(() {
                        _fiadosFallo = true;
                        // 1.38 (ARGON-137 B5): la cifra
                        // anterior NO se queda en el héroe:
                        // con el fallo, los fiados vuelven a
                        // «sin dato» y el total combinado
                        // deja de sumar un número viejo
                        // mientras el subtítulo dice que la
                        // carga falló.
                        _fiadosCup = null;
                        _fiadosUsd = null;
                      });
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
