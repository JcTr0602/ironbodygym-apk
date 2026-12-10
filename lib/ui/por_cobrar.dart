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
    super.dispose();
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
        context,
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
                  if (_vencidosFallo ||
                      _fiadosFallo ||
                      _totalVencidos == null ||
                      _fiadosCup == null ||
                      (_totalVencidos! > 0 && _fiadosCup! > 0))
                    Text(
                      'Vencidos ${_vencidosFallo ? 'no se pudo cargar' : _totalVencidos == null ? '…' : fmtMontoConMoneda(_totalVencidos!, 'CUP')}'
                      ' · Fiados ${_fiadosFallo ? 'no se pudo cargar' : _fiadosCup == null ? '…' : fmtMontoConMoneda(_fiadosCup!, 'CUP')}',
                      style: AppTexto.minuscula.copyWith(
                          color: AppColores.textoSobreOscuroSuave),
                    )
                  else if (_totalVencidos! > 0 || _fiadosCup! > 0)
                    Text(
                      _totalVencidos! > 0
                          ? 'Vencidos ${fmtMontoConMoneda(_totalVencidos!, 'CUP')}'
                          : 'Fiados ${fmtMontoConMoneda(_fiadosCup!, 'CUP')}',
                      style: AppTexto.minuscula.copyWith(
                          color: AppColores.textoSobreOscuroSuave),
                    ),
                  if (!_fiadosFallo && (_fiadosUsd ?? 0) > 0)
                    Text(
                      'Fiados en USD: ${fmtMontoConMoneda(_fiadosUsd!, 'USD')}',
                      style: AppTexto.minuscula.copyWith(
                          color: AppColores.textoSobreOscuroSuave),
                    ),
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
