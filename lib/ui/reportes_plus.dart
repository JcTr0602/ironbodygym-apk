/// G2 (v1.7.0): bandeja «Reportes A++» — reportes de pago del
/// App Plus de los invitados, pendientes de decisión.
///
/// Visible para entrenadores (ven los reportes), pero Confirmar y
/// Rechazar son SOLO del dueño (decisión cerrada de Jc; gate
/// fail-closed con [puedeDecidirReportesPlus]). La decisión se
/// encola como op (confirmar y rechazar son ops distintas:
/// `plus_confirmar_reporte` / `plus_rechazar_reporte`) y la
/// aplica el servidor al sincronizar: esta pantalla nunca finge
/// que el Plus ya quedó activo, solo que la decisión va en
/// camino. Si el reporte ya se resolvió en otro dispositivo, el
/// servidor responde REPORTE_YA_RESUELTO y la op se ve como
/// aviso en «Incidencias de sync», sin cuelgues.
///
/// La lista viene de la RPC `plus_reportes_listar` (contrato en
/// lib/plus_reportes.dart): sin conexión muestra error con
/// reintento, nunca una bandeja «vacía» falsa.
library;

import '../app_log.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../plus_reportes.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'widgets.dart';

class ReportesPlusScreen extends StatefulWidget {
  /// Inyectables en tests: servicio de listado y si el usuario es
  /// el dueño. Null = se resuelven de la sesión real.
  final PlusReportesService? servicio;
  final bool? esDueno;

  const ReportesPlusScreen({super.key, this.servicio, this.esDueno});

  @override
  State<ReportesPlusScreen> createState() => _ReportesPlusScreenState();
}

class _ReportesPlusScreenState extends State<ReportesPlusScreen> {
  late final PlusReportesService _svc =
      widget.servicio ?? PlusReportesService();
  List<ReportePlus> _reportes = [];

  /// PLUS-IMPL-5 (G2): vencidos de los últimos 7 días
  /// para la sección plegada de conciliación (solo
  /// lectura). Vacía = la sección no se pinta.
  List<ReportePlus> _vencidos = [];
  bool _verVencidos = false;
  Set<String> _conOpPendiente = {};

  /// Decisiones encolándose AHORA (bloqueo sincrónico local, como
  /// en ReservasScreen): un segundo toque no puede encolar una
  /// decisión contradictoria sobre el mismo reporte.
  final Set<String> _enCurso = {};
  bool _cargando = true;
  String? _error;

  bool get _puedeDecidir => puedeDecidirReportesPlus(
      esDueno: widget.esDueno ?? AuthService().isOwner);

  bool _bloqueado(ReportePlus r) =>
      _enCurso.contains(r.id) || _conOpPendiente.contains(r.id);

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  int _genCarga = 0;

  Future<void> _cargar() async {
    // 1.36 H-C3 (136-1039, GF-075): token de generación —
    // una carga vieja que termina tarde NO pisa el
    // resultado de la más reciente.
    final gen = ++_genCarga;
    List<ReportePlus>? lista;
    String? error;
    try {
      lista = await _svc.pendientes();
    } catch (_) {
      error = 'Sin conexión o error del servidor. '
          'Los reportes se consultan en vivo; inténtalo de nuevo.';
    }
    // PLUS-IMPL-5: los vencidos recientes de la sección
    // de conciliación — lectura tolerante aparte: si
    // falla, la sección no se pinta y la bandeja sigue.
    List<ReportePlus> vencidos = const [];
    try {
      vencidos = vencidosRecientesPlus(
          await _svc.vencidos(), ahoraHabana());
    } catch (_) {
      // Sin sección esta vez; la bandeja no depende de ella.
    }
    // (1.36 H-B4 136-1038) la lectura de ops va DENTRO del
    // try: si lanza, hay estado de error y la bandera baja
    // (antes quedaba fuera y un throw dejaba la pantalla
    // cargando para siempre, sin error).
    List<Map<String, dynamic>> ops;
    try {
      ops = await LocalDb.instance.pendingOpsLectura();
    } catch (e) {
      AppLog.error('ui', 'reportes_plus_ops_fallo', d: '$e');
      if (!mounted || gen != _genCarga) return;
      setState(() {
        if (lista != null) _reportes = lista;
        _vencidos = vencidos;
        _error = error ??
            'No se pudo leer el estado de los reportes en '
                'este teléfono. Inténtalo de nuevo.';
        _cargando = false;
      });
      return;
    }
    // Yunque 3 (K5-2): lectura AMPLIA (pendingOpsLectura:
    // pendiente + enviada + error), no la del push — el gemelo
    // del arreglo de Reservas D-B2-02 (1.29) que aquí no se
    // había propagado. Con pendingOps, en cuanto la decisión
    // salía del teléfono (estado 'enviada', aún sin aplicar el
    // puente) la tarjeta se desbloqueaba y admitía la decisión
    // CONTRARIA sobre el mismo reporte, que luego rebotaba en
    // el servidor como REPORTE_YA_RESUELTO.
    if (!mounted || gen != _genCarga) return;
    setState(() {
      if (lista != null) _reportes = lista;
      _vencidos = vencidos;
      _error = error;
      _conOpPendiente = reportesPlusConOpPendiente(ops);
      _cargando = false;
    });
  }

  /// PLUS-IMPL-5: la línea «vigente → resultante» de la
  /// tarjeta y del diálogo de confirmación: qué pasa con
  /// la vigencia si el dueño confirma ESTE reporte, con
  /// la proyección D1 que calculó el servidor. Sin
  /// proyección (respuesta anterior al contrato), null:
  /// no se inventa una fecha.
  String? _textoImpacto(ReportePlus r) {
    final proy = r.activoHastaProyectado;
    if (proy == null) return null;
    final paquete = r.meses == 1 ? '1 mes' : '${r.meses} meses';
    final hastaProy = fmtFechaHabana(proy);
    final tipo = r.tipoEfectivo(ahoraHabana());
    if (tipo == 'extension' && r.activoHasta != null) {
      return 'Vigente hasta: ${fmtFechaHabana(r.activoHasta!)} → '
          'si confirmas (+$paquete): pasa al $hastaProy';
    }
    if (tipo == 'renovacion' && r.activoHasta != null) {
      return 'Sin Plus activo (venció el '
          '${fmtFechaHabana(r.activoHasta!)}) → si confirmas '
          '(+$paquete): activo hasta el $hastaProy';
    }
    return 'Sin Plus activo → si confirmas (+$paquete): '
        'activo hasta el $hastaProy';
  }

  Future<void> _decidir(ReportePlus r, bool confirmar,
      {String? motivo, num? montoCup}) async {
    if (_bloqueado(r) || !_puedeDecidir) return;
    // Bloqueo SINCRÓNICO, antes del primer await.
    setState(() => _enCurso.add(r.id));
    try {
      await encolarDecisionPlus(
        LocalDb.instance,
        reporte: r,
        confirmar: confirmar,
        motivo: motivo,
        montoCup: montoCup,
        opUuid: const Uuid().v4(),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _enCurso.remove(r.id));
        mostrarSnack(context, 'No se pudo guardar la decisión. '
                'Inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _enCurso.remove(r.id);
      _conOpPendiente = {..._conOpPendiente, r.id};
    });
    mostrarSnack(context, confirmar
            ? 'Confirmación encolada: el Plus se activa al sincronizar'
            : 'Rechazo encolado: se aplica al sincronizar', significado: SignificadoChip.exito);
    // H-05 Plus (Argón, 1.20): al terminar el push se recarga;
    // sin esto la tarjeta quedaba congelada en «Decisión
    // encolada» hasta salir y volver a entrar, aunque la op
    // ya hubiera salido de la cola.
    unawaited(SyncEngine.instance.push().then((_) {
      if (mounted) _cargar();
    }, onError: (_) {}));
  }

  /// 1.39 (Argón M6-01, residuo — el hallazgo mayor era
  /// FALSO: el servidor SÍ caduca el reporte a las 24 h al
  /// listar y rechaza confirmar/rechazar vencidos): con la
  /// tarjeta abierta desde antes de cruzar las 24 h, la
  /// app aún podía ENCOLAR el intento (el diálogo trae el
  /// bypass de «acepto vencida») y el servidor lo rebotaba
  /// después. Ahora, si la cotización ya cruzó las 24 h,
  /// la bandeja se refresca ANTES de decidir: si el
  /// reporte ya no viene en la lista fresca, venció — se
  /// avisa y no se abre el diálogo. Si el refresco falla
  /// (sin red), se sigue con la tarjeta: el servidor sigue
  /// siendo el juez final. Devuelve el reporte FRESCO a
  /// decidir, o null si ya venció.
  Future<ReportePlus?> _refrescarSiVencida(ReportePlus r) async {
    final vencida = cotizacionPlusSeguramenteVencida(
        creadoEn: r.creadoEn, ahora: ahoraHabana());
    if (!vencida) return r;
    try {
      final frescos = await _svc.pendientes();
      for (final f in frescos) {
        if (f.id == r.id) return f;
      }
      if (mounted) {
        mostrarSnack(context,
            'Esta cotización ya venció (24 h): el reporte '
            'salió de la bandeja.',
            significado: SignificadoChip.alerta);
        await _cargar();
      }
      return null;
    } catch (_) {
      return r;
    }
  }

  Future<void> _confirmar(ReportePlus r0) async {
    if (_bloqueado(r0)) return;
    final r = await _refrescarSiVencida(r0);
    if (r == null || !mounted || _bloqueado(r)) return;
    // El contrato pide `monto_cup` en la confirmación: el dueño
    // puede ajustarlo si la transferencia difiere de lo cotizado
    // (por defecto, el monto del reporte).
    // 1.29 (Oleada 4, barrido): el diálogo vive en un
    // StatefulWidget dueño de su controlador
    // (_DialogoConfirmarPlus); antes se disponía al resolver
    // el showDialog con el campo aún reconstruyéndose en la
    // animación de salida (defecto D-B1-08).
    final monto = await showDialog<double>(
      context: context,
      builder: (_) => _DialogoConfirmarPlus(
        nombre: r.nombre,
        monto: r.monto,
        referencia: r.referencia,
        meses: r.meses,
        // PLUS-IMPL-5: la resultante exacta del servidor,
        // para confirmar con la fecha a la vista.
        impacto: _textoImpacto(r),
        // Yunque B (YB-FLU-03): con la cotización vencida el
        // diálogo exige aceptarlo expresamente (checkbox)
        // antes de habilitar «Confirmar».
        cotizacionVencida: cotizacionPlusSeguramenteVencida(
            creadoEn: r.creadoEn, ahora: ahoraHabana()),
      ),
    );
    if (monto != null && mounted) {
      await _decidir(r, true, montoCup: monto);
    }
  }

  Future<void> _rechazar(ReportePlus r0) async {
    if (_bloqueado(r0)) return;
    // 1.39 (Argón M6-01, residuo): el mismo refresco
    // previo que al confirmar (ver _refrescarSiVencida).
    final r = await _refrescarSiVencida(r0);
    if (r == null || !mounted || _bloqueado(r)) return;
    // 1.29 (Oleada 4, barrido): StatefulWidget dueño de su
    // controlador (_DialogoRechazarPlus); antes se disponía
    // al resolver el showDialog (defecto D-B1-08).
    final motivo = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoRechazarPlus(
        nombre: r.nombre,
        monto: r.monto,
        referencia: r.referencia,
        meses: r.meses,
      ),
    );
    if (motivo != null && mounted) {
      await _decidir(r, false, motivo: motivo);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(context, 'Reportes App Plus'),
      body: Column(
        children: [
          // 1.38 (DES-FL-01): banda compacta, como el resto de
          // pantallas de la zona — la variante grande era un
          // cartel invasivo para un estado (Reglas 2 y 10).
          const SyncBanner(compact: true),
          Expanded(
            // 1.36 H-C3 (136-1042, GF-078): los estados se
            // cruzan con la animación de la casa.
            child: CruceEstados(
              estado: _cargando
                  ? 'cargando'
                  : _error != null
                      ? 'error'
                      : 'contenido',
              child: _cuerpo(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cuerpo() {
    if (_cargando) {
      return const EstadoCargando(texto: 'Cargando reportes…');
    }
    if (_error != null) {
      // 1.36 H-C3 (136-1040, GF-076): el cuerpo de error es
      // DESLIZABLE (en pantallas bajas el botón Reintentar
      // quedaba fuera del Center fijo).
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded,
                  size: 40, color: AppColores.textoSecundario(context)),
              const SizedBox(height: AppEspacio.md),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: AppTexto.secundario),
              const SizedBox(height: AppEspacio.md),
              FilledButton.icon(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Reintentar'),
                onPressed: () {
                  setState(() => _cargando = true);
                  _cargar();
                },
              ),
            ],
          ),
        ),
      );
    }
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          if (!_puedeDecidir)
            const Padding(
              padding: EdgeInsets.only(bottom: AppEspacio.md),
              child: Tarjeta(
                child: Row(
                  children: [
                    Icon(Icons.lock_rounded,
                        color: AppColores.naranja),
                    SizedBox(width: AppEspacio.sm),
                    Expanded(
                      child: Text(
                        'Puedes ver los reportes; confirmar o '
                        'rechazar el pago es solo del dueño.',
                        style: AppTexto.secundario,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_reportes.isEmpty)
            const EstadoVacio(
              icono: Icons.star_outline_rounded,
              titulo: 'Sin reportes pendientes',
              subtitulo:
                  'Cuando un invitado reporte el pago de su App '
                  'Plus, aparecerá aquí para que el dueño lo '
                  'confirme.',
            )
          else
            for (final r in _reportes) _tarjeta(r),
          // PLUS-IMPL-5 (G2): los vencidos de la semana,
          // PLEGADOS y de solo lectura — conciliar un
          // ingreso huérfano sin ensuciar la bandeja de
          // pendientes. Sin vencidos, la sección no
          // existe (cero espacios muertos).
          if (_vencidos.isNotEmpty) _seccionVencidos(),
        ],
      ),
    );
  }

  /// PLUS-IMPL-5 (G2): la sección plegada «Vencidos
  /// recientes (7 días)»: filas compactas de solo lectura
  /// (sin botones de decisión: su ventana ya cerró).
  Widget _seccionVencidos() {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () =>
                  setState(() => _verVencidos = !_verVencidos),
              child: Row(
                children: [
                  Icon(
                    _verVencidos
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: AppColores.textoSecundario(context),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  const Expanded(
                    child: Text('Vencidos recientes (7 días)',
                        style: AppTexto.titulo),
                  ),
                  Text('${_vencidos.length}',
                      style: AppTexto.metadato),
                ],
              ),
            ),
            if (_verVencidos) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Solo lectura: la ventana de 24 h cerró sin '
                'decisión. Si un ingreso de la tarjeta no '
                'cuadra, puede ser uno de estos: el invitado '
                'debe cotizar y re-reportar con la misma '
                'referencia.',
                style: AppTexto.secundario,
              ),
              for (final v in _vencidos) _filaVencido(v),
            ],
          ],
        ),
      ),
    );
  }

  Widget _filaVencido(ReportePlus v) {
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(v.nombre, style: AppTexto.etiqueta)),
              Text('${fmtMonto(v.monto)} CUP',
                  style: AppTexto.metadato),
            ],
          ),
          _fila(Icons.receipt_long_rounded,
              'Referencia: ${v.referencia} · ${v.rotuloPaquete}'),
          if (v.instanteVencimiento != null)
            _fila(Icons.timer_off_rounded,
                'Venció el ${fmtFechaHabana(v.instanteVencimiento!)}'),
        ],
      ),
    );
  }

  Widget _tarjeta(ReportePlus r) {
    final bloqueado = _bloqueado(r);
    // PLUS-IMPL-5: el tipo de la operación, calculado una
    // vez para el chip y la línea de impacto.
    final tipo = r.tipoEfectivo(ahoraHabana());
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(r.nombre, style: AppTexto.titulo),
                ),
                Text('${fmtMonto(r.monto)} CUP',
                    style: AppTexto.titulo.copyWith(
                        color: AppColores.naranja)),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            // PLUS-IMPL-5: el TIPO de la operación y el
            // historial del invitado, de un vistazo — una
            // extensión sobre un Plus vivo no se decide
            // como una primera compra, ni la compra #5 de
            // un buen pagador como la #1.
            Row(
              children: [
                ChipEstado.semantico(
                  texto: rotuloTipoReportePlus(tipo),
                  significado: switch (tipo) {
                    'extension' => SignificadoChip.info,
                    'renovacion' => SignificadoChip.alerta,
                    _ => SignificadoChip.exito,
                  },
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: Text(
                    r.comprasPrevias > 0
                        ? 'Compra #${r.numeroCompra} de este invitado'
                        : 'Primera compra de este invitado',
                    style: AppTexto.metadato,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppEspacio.xs),
            _fila(Icons.phone_rounded, r.telefono.isEmpty
                ? 'Sin teléfono'
                : r.telefono),
            _fila(Icons.receipt_long_rounded,
                'Referencia: ${r.referencia}'),
            // Multimes (pieza 4 de Gestión): el paquete va EN
            // LA FILA, junto al monto — con paquetes de varios
            // meses, el monto solo ya no dice qué se aprueba.
            _fila(Icons.inventory_2_rounded,
                'Paquete: ${r.rotuloPaquete}'),
            // PLUS-IMPL-5: la proyección D1 del servidor en
            // la fila — vigente → resultante si confirma.
            if (_textoImpacto(r) case final impacto?)
              _fila(Icons.event_rounded, impacto),
            if (r.banco.isNotEmpty)
              _fila(Icons.account_balance_rounded, r.banco),
            if (r.movilOrigen.isNotEmpty)
              _fila(Icons.smartphone_rounded,
                  'Desde el móvil ${r.movilOrigen}'),
            if (r.creadoEn != null)
              _fila(Icons.schedule_rounded,
                  'Reportado ${hace(r.creadoEn)}'),
            // Alerta del servidor (ajuste 1 de Argón): la
            // referencia ya apareció en un reporte rechazado. Se
            // avisa; NO se bloquea la confirmación.
            if (r.alertaReferenciaRechazada)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ojo: esta referencia ya apareció en un '
                        'reporte rechazado. Revísala bien antes de '
                        'confirmar.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // PLUS-IMPL-5: re-reporte de una referencia cuya
            // solicitud VENCIDA caducó — la transferencia se
            // busca en la fecha de aquella solicitud, no en
            // la de este reporte. Se avisa; no se bloquea.
            if (r.alertaReferenciaVencida)
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.history_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Re-reporte: esta referencia estuvo en '
                        'una solicitud que venció sin '
                        'confirmarse. Busca la transferencia en '
                        'la fecha de aquella solicitud, no en '
                        'la de este reporte.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            // Yunque B (YB-FLU-03): la cotización de este
            // reporte venció seguro (reporte de más de 24 h):
            // se avisa en la tarjeta y el diálogo de
            // confirmación exigirá aceptarlo expresamente.
            if (!bloqueado &&
                cotizacionPlusSeguramenteVencida(
                    creadoEn: r.creadoEn, ahora: ahoraHabana()))
              Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.timer_off_rounded,
                        size: 16, color: AppColores.alerta),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'La cotización de este reporte ya venció '
                        '(más de 24 h): el precio puede haber '
                        'cambiado. Al confirmar aceptas el monto '
                        'reportado tal cual.',
                        style: AppTexto.metadato.copyWith(color: AppColores.alerta, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppEspacio.sm),
            if (bloqueado)
              Row(
                children: [
                  Icon(Icons.sync_rounded,
                      size: 16, color: AppColores.info),
                  SizedBox(width: 8),
                  // 1.36 H-C3 (136-1040, GF-076): el texto
                  // va en Expanded (no desborda en pantallas
                  // estrechas).
                  Expanded(
                    child: Text(
                        'Decisión encolada: se aplica al sincronizar',
                        style: AppTexto.metadato.copyWith(color: AppColores.info, fontWeight: FontWeight.w600)),
                  ),
                  // 1.36 H-C3 (136-1042, GF-078): con la op
                  // aún pendiente, la tarjeta ofrece
                  // reintentar el envío sin salir.
                  if (_conOpPendiente.contains(r.id) &&
                      !_enCurso.contains(r.id))
                    TextButton(
                      onPressed: () {
                        unawaited(SyncEngine.instance
                            .push()
                            .then((_) {
                          if (mounted) _cargar();
                        }, onError: (_) {}));
                      },
                      child: const Text('Reintentar envío'),
                    ),
                ],
              )
            else if (_puedeDecidir)
              Row(
                children: [
                  Expanded(
                    child: BotonPrimario(
                      texto: 'Confirmar',
                      icono: Icons.check_rounded,
                      onPressed: () => _confirmar(r),
                    ),
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(
                    child: BotonSecundario(
                      texto: 'Rechazar',
                      icono: Icons.close_rounded,
                      onPressed: () => _rechazar(r),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _fila(IconData icono, String texto) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(icono,
              size: 15, color: AppColores.textoSecundario(context)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(texto, style: AppTexto.secundario),
          ),
        ],
      ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Confirmar pago App
/// Plus» como StatefulWidget DUEÑO de su controlador,
/// dispuesto en dispose() — el patrón de la casa. La
/// validación del monto (finito y > 0) vive dentro, como
/// antes con el StatefulBuilder. Devuelve el monto
/// confirmado; null al cancelar.
class _DialogoConfirmarPlus extends StatefulWidget {
  const _DialogoConfirmarPlus({
    required this.nombre,
    required this.monto,
    required this.referencia,
    this.meses = 1,
    this.cotizacionVencida = false,
    this.impacto,
  });

  final String nombre;
  final double monto;
  final String referencia;

  /// PLUS-IMPL-5: la línea «vigente → resultante» con la
  /// proyección del servidor (la misma de la tarjeta);
  /// null si la respuesta no trajo proyección.
  final String? impacto;

  /// Multimes (pieza 4 de Gestión): paquete del reporte. El
  /// diálogo nombra SUS días (meses × 30), no un «30 días»
  /// fijo, y el aviso de descuadre lo compara contra el
  /// precio de ESTE paquete (el monto reportado).
  final int meses;

  /// Yunque B (YB-FLU-03): la cotización del reporte venció
  /// seguro (>24 h): el diálogo lo dice y exige marcar la
  /// aceptación expresa antes de confirmar.
  final bool cotizacionVencida;

  @override
  State<_DialogoConfirmarPlus> createState() =>
      _DialogoConfirmarPlusState();
}

class _DialogoConfirmarPlusState extends State<_DialogoConfirmarPlus> {
  late final TextEditingController _ctrl;
  bool _errorMonto = false;
  bool _aceptoVencida = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
        text: widget.monto % 1 == 0
            ? '${widget.monto.toInt()}'
            : '${widget.monto}');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _confirmar() {
    final v = double.tryParse(_ctrl.text.trim().replaceAll(',', '.'));
    // Finito y > 0: tryParse acepta «NaN»/«Infinity» y con
    // NaN ninguna comparación los frenaría.
    if (!montoConfirmacionPlusValido(v)) {
      setState(() => _errorMonto = true);
      return;
    }
    Navigator.pop(context, v);
  }

  int get _dias => widget.meses * 30;

  String get _rotuloPaquete => widget.meses == 1
      ? '1 mes · 30 días'
      : '${widget.meses} meses · $_dias días';

  /// Multimes (D3): el monto tecleado ya no coincide con el
  /// precio del paquete cotizado (el monto del reporte). El
  /// diálogo lo avisa EN VIVO, mientras se edita: los días
  /// del paquete se otorgan igual y el monto solo ajusta el
  /// ingreso. Texto ilegible o inválido no es descuadre (lo
  /// marca el error del campo al confirmar).
  bool get _descuadra {
    final v = double.tryParse(_ctrl.text.trim().replaceAll(',', '.'));
    return montoPlusDescuadrado(
        montoReportado: widget.monto, montoEditado: v);
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Confirmar pago App Plus',
      iconoTitulo: Icons.star_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${widget.nombre} reportó ${fmtMonto(widget.monto)} CUP '
              'por transferencia (referencia ${widget.referencia}).'
              '\n\nPaquete: $_rotuloPaquete.'
              '\n\nAl confirmar, el invitado recibe $_dias días '
              'de App Plus, sumados al final de su Plus actual '
              'si aún lo tiene vigente, desde que el servidor '
              'procese la confirmación.'),
          // PLUS-IMPL-5: la resultante exacta, con la
          // fecha a la vista al decidir.
          if (widget.impacto != null) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(widget.impacto!,
                style: AppTexto.secundario
                    .copyWith(fontWeight: FontWeight.w600)),
          ],
          // Yunque B (YB-FLU-03): reconfirmación expresa con
          // la cotización vencida — sin marcarla, «Confirmar»
          // queda deshabilitado.
          if (widget.cotizacionVencida) ...[
            const SizedBox(height: AppEspacio.md),
            Text(
              '⚠️ La cotización de este reporte ya venció '
              '(pasaron más de 24 h desde el reporte): el '
              'precio pudo haber cambiado.',
              // 1.36 H-C3 (136-1041, GF-077): tokens de la
              // casa, no TextStyle crudo.
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alerta,
                  fontWeight: FontWeight.w600),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _aceptoVencida,
              onChanged: (v) =>
                  setState(() => _aceptoVencida = v ?? false),
              title: const Text(
                  'Confirmo de todos modos, al monto reportado'),
            ),
          ],
          const SizedBox(height: AppEspacio.md),
          TextField(
            controller: _ctrl,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            // Multimes: repintar al teclear para que el aviso
            // de descuadre aparezca en vivo.
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Monto confirmado (CUP)',
              border: const OutlineInputBorder(),
              errorText: _errorMonto
                  ? 'Escribe un monto válido mayor que 0'
                  : null,
            ),
          ),
          // Multimes (D3): aviso de descuadre — editar el
          // monto NO cambia los días del paquete; solo el
          // ingreso. Para el pago que no corresponde, la vía
          // es Rechazar con motivo.
          if (_descuadra) ...[
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Ojo: el monto no coincide con el paquete de '
              '${widget.meses == 1 ? '1 mes' : '${widget.meses} meses'} '
              '(${fmtMonto(widget.monto)} CUP): el invitado '
              'recibirá igualmente los $_dias días del paquete '
              'y el ingreso quedará por el monto que confirmes.',
              style: AppTexto.secundario.copyWith(
                  color: AppColores.alerta,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          // Yunque B (YB-FLU-03): con la cotización vencida,
          // sin la aceptación expresa no se confirma.
          // 1.36 H-C3 (136-1041, GF-077): la validez del monto
          // se recalcula EN VIVO (onChanged ya repinta): con
          // el monto inválido el botón nace deshabilitado, no
          // espera al toque para decirlo.
          onPressed: (widget.cotizacionVencida && !_aceptoVencida) ||
                  !montoConfirmacionPlusValido(double.tryParse(
                      _ctrl.text.trim().replaceAll(',', '.')))
              ? null
              : _confirmar,
          child: const Text('Confirmar'),
        ),
      ],
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): «Rechazar reporte
/// App Plus» como StatefulWidget DUEÑO de su controlador,
/// dispuesto en dispose() — el patrón de la casa. El motivo
/// es obligatorio (error en línea, como antes). Devuelve el
/// motivo recortado; null al cancelar.
class _DialogoRechazarPlus extends StatefulWidget {
  const _DialogoRechazarPlus({
    required this.nombre,
    required this.monto,
    required this.referencia,
    this.meses = 1,
  });

  final String nombre;
  final double monto;
  final String referencia;

  /// Multimes (pieza 4 de Gestión): paquete del reporte; el
  /// resumen del rechazo también lo nombra (quien decide un
  /// rechazo también debe saber qué paquete está tumbando).
  final int meses;

  @override
  State<_DialogoRechazarPlus> createState() =>
      _DialogoRechazarPlusState();
}

class _DialogoRechazarPlusState extends State<_DialogoRechazarPlus> {
  final _ctrl = TextEditingController();
  bool _errorMotivo = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _rechazar() {
    if (_ctrl.text.trim().isEmpty) {
      setState(() => _errorMotivo = true);
      return;
    }
    Navigator.pop(context, _ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Rechazar reporte App Plus',
      iconoTitulo: Icons.star_border_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${widget.nombre} · ${fmtMonto(widget.monto)} CUP · '
              'ref. ${widget.referencia} · '
              'Paquete: ${widget.meses == 1 ? '1 mes · 30 días' : '${widget.meses} meses · ${widget.meses * 30} días'}'),
          const SizedBox(height: AppEspacio.md),
          TextField(
            controller: _ctrl,
            // 1.36 H-C3 (136-1041, GF-077): la validez se
            // recalcula al teclear: «Rechazar» solo se
            // habilita con el motivo escrito.
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Motivo (obligatorio, lo ve el invitado)',
              border: const OutlineInputBorder(),
              errorText:
                  _errorMotivo ? 'Escribe el motivo del rechazo' : null,
            ),
            maxLength: 200,
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _ctrl.text.trim().isEmpty ? null : _rechazar,
          child: const Text('Rechazar'),
        ),
      ],
    );
  }
}
