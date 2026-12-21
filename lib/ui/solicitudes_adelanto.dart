/// Solicitudes de adelanto (v1.12.0, Bloque 3 F3 — SOLO dueño).
/// Lista del espejo `solicitudes_adelanto`: pendientes primero.
/// Al aprobar, el dueño ELIGE método y destino ANTES de
/// confirmar (contrato a7556fd) — P-GES-87: SIN preselección,
/// «Aprobar» deshabilitado hasta elegir, y lo elegido queda
/// REGISTRADO (la fila resuelta y la decisión encolada enseñan
/// método+destino): «Nómina» (solo descuenta de la nómina del
/// mes) o «Pendiente a entregar» (descuenta del pendiente a
/// entregar de la gaveta del entrenador y ADEMÁS aparece en su
/// libro de nómina). Al rechazar, el motivo es obligatorio y
/// la solicitud se enseña delante. Todo viaja por sync_ops
/// (la decisión sube cuando haya red).
/// 1.39 (Argón M6-02): el espejo NO se toca al decidir — la
/// decisión vive en la cola y se pinta como overlay sobre la
/// fila (encolada / error / rechazada por el servidor). Si el
/// servidor la rechaza, la fila vuelve sola a pendiente,
/// accionable, con el motivo a la vista.
library;

import 'package:flutter/material.dart';

import '../auth.dart';
import '../bloque3.dart';
import '../negocio.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../errores_sync.dart';
import '../app_log.dart';

class SolicitudesAdelantoScreen extends StatefulWidget {
  const SolicitudesAdelantoScreen({super.key});
  @override
  State<SolicitudesAdelantoScreen> createState() =>
      _SolicitudesAdelantoScreenState();
}

class _SolicitudesAdelantoScreenState
    extends State<SolicitudesAdelantoScreen> {
  bool _cargando = true;
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  // P-GES-87 (B-10): la fila que se está resolviendo; TODAS
  // las acciones de decisión se deshabilitan mientras hay una
  // en curso, pero solo ESA fila muestra el progreso.
  String? _solicitudActuandoId;
  bool get _actuando => _solicitudActuandoId != null;
  List<SolicitudAdelanto> _lista = [];
  // 20×20 T5 · M01-10: la última carga no pudo leer las
  // ops de resolución — la lista es el espejo SIN overlay
  // y la pantalla lo avisa (no es la foto completa).
  bool _resolucionesNoLeidas = false;
  // 1.50 (A9f-19): ids ya decididos EN ESTA PANTALLA. La
  // fila se desactiva por el overlay que trae la recarga;
  // si la recarga silenciosa tras decidir FALLA, la lista
  // pintada es la de antes de encolar y la fila volvía a
  // ser accionable: una segunda decisión sobre la misma
  // solicitud. Con este recuerdo local, la fila decidida
  // no se reactiva aunque la recarga no llegue.
  final Set<String> _idsDecididasLocal = {};

  // P-GES-87 (A-07): secuencia de cargas — una respuesta vieja
  // (pull-to-refresh o recarga tras decidir) nunca sobrescribe
  // a una más nueva que terminó antes.
  int _cargaSeq = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// P-GES-87 (A-06/A-07 + B-01): UNA sola vía de carga. La
  /// completa (inicio/reintento) enseña el estado de carga; la
  /// SILENCIOSA (pull-to-refresh y recarga tras decidir)
  /// conserva la lista pintada y solo la sustituye al llegar
  /// el dato nuevo — nunca vuelve al spinner con datos ya en
  /// pantalla. Cada llamada lleva su secuencia: si otra carga
  /// más nueva ya terminó, esta respuesta se descarta entera.
  Future<void> _cargar({bool silencioso = false}) async {
    final seq = ++_cargaSeq;
    final completa = !silencioso || _lista.isEmpty;
    if (completa && mounted) {
      setState(() {
        _cargando = true;
        _errorCarga = null;
      });
    }
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    try {
      final lista =
          await SolicitudesAdelantoService.instance.todasParaDueno();
      lista.sort((a, b) {
        final pa = a.pendiente ? 0 : 1;
        final pb = b.pendiente ? 0 : 1;
        if (pa != pb) return pa - pb;
        return (b.creadoEn ?? '').compareTo(a.creadoEn ?? '');
      });
      if (!mounted || seq != _cargaSeq) return;
      setState(() {
        _lista = lista;
        _resolucionesNoLeidas =
            SolicitudesAdelantoService.instance.resolucionesNoLeidas;
        _errorCarga = null;
        _cargando = false;
      });
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos). En silencioso con
      // lista pintada, el error no borra el contenido: se
      // anota y la lista buena se queda.
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (!mounted || seq != _cargaSeq) return;
      setState(() {
        _cargando = false;
        if (completa) _errorCarga = mensajeErrorAmable(e);
      });
    }
  }

  void _snack(String texto) {
    if (!mounted) return;
    mostrarSnack(context, texto);
  }

  /// 20×20 T5 · S08-105 + M01-07: «accionable» es UN solo
  /// predicado para la cabecera, las secciones y el tinte:
  /// pendiente, con nombre, con monto LEÍDO y válido, y
  /// sin decisión viva en la cola. Una pendiente no
  /// accionable (sin nombre, sin monto legible o ya
  /// decidida en este teléfono) no se pinta como «Por
  /// decidir» ni con el tinte de alerta.
  bool _esAccionable(SolicitudAdelanto s) {
    final nombreCrudo =
        (s.entrenadorNombre ?? s.entrenador)?.trim() ?? '';
    if (!s.pendiente || nombreCrudo.isEmpty || !s.montoValido) {
      return false;
    }
    final overlay = s.estadoOpResolucion ??
        (_idsDecididasLocal.contains(s.id) ? 'encolada' : null);
    return overlay != 'encolada' && overlay != 'error';
  }

  /// M01-07: el importe solo se pinta si se leyó de
  /// verdad; un monto ilegible no se presenta como 0 CUP.
  String _montoTxt(SolicitudAdelanto s) =>
      s.montoLegible ? '${fmtMonto(s.monto)} CUP' : 'importe sin leer';

  /// Diálogo de aprobación con el selector de destino OBLIGATORIO
  /// antes de confirmar (el dueño ve qué significa cada destino).
  /// Fase A 2026-10-25 (B1): también se elige CÓMO se paga el
  /// adelanto; por transferencia, «Pendiente a entregar» no está
  /// disponible (una transferencia no sale de la gaveta) y el
  /// destino se fuerza a «Nómina» antes de enviar.
  Future<void> _aprobar(SolicitudAdelanto s) async {
    // P2#9: aprobar es escritura solo-dueño (defensa además del
    // botón: la pantalla puede estar abierta con cambio de sesión).
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede aprobar adelantos.');
      return;
    }
    // 1.25 T118 (F2-12): diálogo propio con DialogoApp y
    // RadioGroup (antes AlertDialog crudo con la API de radios
    // deprecada).
    final eleccion = await showDialog<
        ({String metodo, String destino})>(
      context: context,
      builder: (ctx) => _DialogoAprobarAdelanto(solicitud: s),
    );
    if (eleccion == null || !mounted) return;
    // 1.50 (A9f-22): la sesión pudo cambiar con el diálogo
    // abierto (la propia pantalla contempla ese caso): el
    // rol se re-comprueba ANTES de escribir, no solo al
    // entrar.
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede aprobar adelantos.');
      return;
    }
    final metodo = eleccion.metodo;
    final destino = eleccion.destino;

    // B1: el destino efectivo (forzado) es el que se muestra.
    final destinoFinal =
        destinoEfectivoF3(metodo: metodo, destino: destino);
    setState(() => _solicitudActuandoId = s.id);
    try {
      await SolicitudesAdelantoService.instance.resolver(
          solicitud: s,
          aprobar: true,
          destino: destino,
          metodo: metodo);
      // 1.50 (A9f-19): decisión encolada — la fila queda
      // marcada como decidida en esta pantalla pase lo que
      // pase con la recarga silenciosa.
      _idsDecididasLocal.add(s.id);
      // 1.39 (G-A-27): resolver() solo ENCOLA la op (el
      // espejo no se toca; la fila lo enseña como overlay
      // «Decisión en cola»): el snack dice el estado real,
      // como el «Adelanto registrado (se sincronizará)» de
      // Nómina — aprobado aquí no es aprobado en el servidor.
      // P-GES-87: el acuse nombra persona, importe, MÉTODO y
      // destino: el método queda registrado en la op y en la
      // fila, no solo en el aire.
      // M01-09: si el destino elegido fue forzado por el
      // método, el acuse lo NOMBRA — nunca un forzado en
      // silencio.
      _snack('${destinoFueForzadoF3(metodo: metodo, destino: destino) ? 'Destino ajustado: por transferencia no sale de la gaveta; quedó en Nómina. ' : ''}'
          'Adelanto aprobado para '
          '${s.entrenadorNombre ?? s.entrenador ?? 'Entrenador'}: '
          '${fmtMonto(s.monto)} CUP en '
          '${metodo == 'efectivo' ? 'efectivo' : 'transferencia'} → '
          '${destinoFinal == 'nomina' ? 'Nómina' : 'Pendiente a entregar'} '
          '(se sincronizará).');
      await _cargar(silencioso: true);
    } catch (e) {
      AppLog.error('solicitudes_adelanto', 'aprobar_fallo', d: '$e');
      _snack('No se pudo aprobar: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) setState(() => _solicitudActuandoId = null);
    }
  }

  Future<void> _rechazar(SolicitudAdelanto s) async {
    // P2#9: igual que _aprobar.
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede rechazar adelantos.');
      return;
    }
    // F2-12: diálogo propio (posee y dispone su controlador;
    // antes quedaba sin disponer).
    // P-GES-87 (B-09): el diálogo de rechazo recibe la
    // solicitud y la enseña DELANTE (nombre, importe y lo que
    // pidió) mientras se escribe el motivo.
    final motivo = await showDialog<String>(
      context: context,
      builder: (ctx) => _DialogoRechazarAdelanto(solicitud: s),
    );
    if (motivo == null || motivo.isEmpty || !mounted) return;
    // 1.50 (A9f-22): re-chequeo de rol tras el diálogo,
    // igual que en _aprobar.
    if (!AuthService().isOwner) {
      _snack('Solo el dueño puede rechazar adelantos.');
      return;
    }
    setState(() => _solicitudActuandoId = s.id);
    try {
      await SolicitudesAdelantoService.instance
          .resolver(solicitud: s, aprobar: false, motivo: motivo);
      // 1.50 (A9f-19): idem al aprobar — decidida en local.
      _idsDecididasLocal.add(s.id);
      // 1.39 (G-A-27): solo encolada — «(se sincronizará)».
      _snack('Solicitud de '
          '${s.entrenadorNombre ?? s.entrenador ?? 'Entrenador'} '
          '(${fmtMonto(s.monto)} CUP) rechazada (se sincronizará).');
      await _cargar(silencioso: true);
    } catch (e) {
      AppLog.error('solicitudes_adelanto', 'rechazar_fallo', d: '$e');
      _snack('No se pudo rechazar: ${mensajeErrorAmable(e)}');
    } finally {
      if (mounted) setState(() => _solicitudActuandoId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    // P2#9: pantalla SOLO dueño sin guarda.
    if (!AuthService().isOwner) {
      return pantallaSoloDueno(
          appBar: appBarIron( 'Solicitudes de adelanto'),
          subtitulo: 'Solo el dueño ve esta pantalla.');
    }
    return Scaffold(
      appBar: appBarIron( 'Solicitudes de adelanto'),
      body: Column(
        children: [
          const SyncBanner(compact: true),
          // M01-10: sin overlay legible, la lista es solo
          // el espejo — se avisa con reintento, no se pinta
          // como foto completa.
          if (_resolucionesNoLeidas)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
              child: Row(children: [
                const Expanded(
                  child: Text(
                    'No se pudieron leer las decisiones locales: '
                    'alguna decisión ya tomada puede no verse '
                    'en esta lista.',
                    style: AppTexto.secundario,
                  ),
                ),
                TextButton(
                  onPressed: () => _cargar(silencioso: true),
                  child: const Text('Reintentar'),
                ),
              ]),
            ),
          Expanded(
            // 1.23 T7: cruce por tipo de estado (la key es solo
            // el tipo, nunca los datos).
            child: CruceEstados(
              estado: _cargando
                  ? 'cargando'
                  : _errorCarga != null
                      ? 'error'
                      : _lista.isEmpty
                          ? 'vacio'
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
      // F2G-32: la bandeja carga con SU esqueleto (regla
      // UI-09: pantalla completa = esqueleto de su forma,
      // nunca spinner de cuerpo).
      return const SkeletonAdelantos();
    }
    // (136-802) fallo de carga: error con reintento, no vacío.
    if (_errorCarga != null) {
      return EstadoError(
        titulo: 'No se pudieron cargar las solicitudes',
        detalle: _errorCarga,
        onReintentar: () {
          setState(() {
            _errorCarga = null;
            _cargando = true;
          });
          _cargar();
        },
      );
    }
    if (_lista.isEmpty) {
      // 1.23 B7: vacío compartido del sistema.
      return EstadoVacio(
        icono: Icons.payments_rounded,
        titulo: 'No hay solicitudes de adelanto.',
        subtitulo: 'Nadie ha pedido un adelanto todavía.',
        textoAccion: 'Actualizar',
        onAccion: _cargar,
      );
    }
    // 1.25 T118 (F2-12): cabecera con lo que espera decisión —
    // antes el dueño aprobaba una a una sin ver el total.
    // 1.39 (Argón M6-02): «por decidir» cuenta solo lo
    // ACCIONABLE: una fila con la decisión ya encolada (o en
    // error de subida) no espera decisión, espera sync.
    // 20×20 T2 · S08-104: la cabecera usa el MISMO
    // predicado «accionable» que las filas (decidible:
    // pendiente con nombre y monto; overlay con el
    // recuerdo local de decididas): contaba con solo el
    // overlay del servidor e incluía filas sin
    // nombre/monto y recién decididas si la recarga
    // silenciosa había fallado — cabecera y filas no
    // reconciliaban.
    // S08-105: la cabecera cuenta con el predicado ÚNICO
    // _esAccionable (el mismo de las filas y las
    // secciones): una pendiente sin nombre, sin monto
    // legible o ya decidida no es «por decidir».
    final pendientes = _lista.where(_esAccionable).toList();
    final totalPendiente =
        pendientes.fold<double>(0, (a, s) => a + s.monto);
    return FadeEntrada(
      child: Column(
        children: [
          if (pendientes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.lg, AppEspacio.lg, 0),
              child: Tarjeta(
                child: Row(
                  children: [
                    Icon(Icons.pending_actions_rounded,
                        // P-GES-95: icono con el rol *Texto.
                        color: AppColores.alertaTexto(context)),
                    const SizedBox(width: AppEspacio.sm),
                    Expanded(
                      // SL-5B G07-11: el total pedido se
                      // asienta con MontoAnimado, no salta
                      // en el Text crudo de la cabecera.
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              '${pendientes.length} solicitud${pendientes.length == 1 ? '' : 'es'} '
                              'por decidir · ',
                              style: AppTexto.cuerpo,
                            ),
                          ),
                          MontoAnimado(
                            valor: totalPendiente,
                            formato: (v) =>
                                '${fmtMonto(v)} CUP pedidos',
                            // F2G-31: el total con peso de
                            // cifra, no cuerpo llano.
                            style: AppTexto.subtitulo,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: RefrescoIron(
        // P-GES-87: refresco SILENCIOSO (la lista no vuelve
        // al spinner) y bloqueado mientras una decisión está
        // en curso (antes se podía refrescar a mitad de
        // aprobar/rechazar y pisar el desenlace).
        onRefresh: () async {
          if (_actuando) return;
          await _cargar(silencioso: true);
        },
        child: ListView.builder(
          padding: const EdgeInsets.all(AppEspacio.lg),
          itemCount: _lista.length,
          itemBuilder: (ctx, i) {
            final s = _lista[i];
            final nombreCrudo =
                (s.entrenadorNombre ?? s.entrenador)?.trim() ?? '';
            // F2G-31: sin nombre o sin monto la fila NO es
            // decidible — no se fabrica un «Entrenador»
            // genérico sobre el que aprobar dinero.
            final nombre =
                nombreCrudo.isEmpty ? 'Solicitud sin nombre' : nombreCrudo;
            final decidible = s.pendiente &&
                nombreCrudo.isNotEmpty &&
                s.montoValido;
            // 1.39 (Argón M6-02): con una decisión viva en la
            // cola (encolada o en error) la fila no se puede
            // volver a decidir; si el servidor la RECHAZÓ, la
            // fila vuelve a ser accionable y el motivo se ve.
            // 1.50 (A9f-19): el recuerdo local de decididas
            // suple el overlay cuando la recarga silenciosa
            // no llegó (la fila pintada es anterior a la
            // decisión ya encolada).
            final overlay = s.estadoOpResolucion ??
                (_idsDecididasLocal.contains(s.id)
                    ? 'encolada'
                    : null);
            // S08-105: el predicado ÚNICO de la clase.
            final accionable = _esAccionable(s);
            // F2G-31: la lista se separa en dos secciones
            // nombradas — «Por decidir» y «Resueltas» — con
            // su rótulo donde cambia el grupo (la ordenación
            // ya trae pendientes primero).
            // S08-105: la sección «Por decidir» solo
            // agrupa lo ACCIONABLE; una pendiente no
            // accionable cae en «Resueltas» a efectos de
            // rótulo (su aviso propio explica por qué no
            // se puede decidir).
            final encabezado = i == 0
                ? (accionable ? 'Por decidir' : 'Resueltas')
                : (!accionable && _esAccionable(_lista[i - 1]))
                    ? 'Resueltas'
                    : null;
            final tarjetaFila = Padding(
              padding: const EdgeInsets.only(bottom: AppEspacio.md),
              child: Tarjeta(
                // S08-105: el tinte de alerta es de lo
                // accionable, no de todo pendiente.
                color: accionable
                    ? AppColores.alerta.withValues(alpha: 0.10)
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$nombre · ${_montoTxt(s)}',
                            style: AppTexto.subtitulo,
                          ),
                        ),
                        if (overlay != null)
                          _chipOverlay(s)
                        else
                          _chipEstado(s.estado),
                      ],
                    ),
                    const SizedBox(height: 4),
                    // F2G-31: un solo «Motivo» etiquetado en
                    // toda la pantalla (antes el de la
                    // solicitud iba sin etiqueta y el de la
                    // resolución con ella).
                    if (s.motivo.isNotEmpty)
                      Text('Motivo: «${s.motivo}»',
                          style: AppTexto.cuerpo),
                    if (s.pendiente && !decidible)
                      Text(
                        nombreCrudo.isEmpty
                            ? 'Falta el nombre del entrenador: no se puede decidir hasta que la solicitud llegue completa.'
                            : 'Falta el monto: no se puede decidir hasta que la solicitud llegue completa.',
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.alertaTexto(context),
                            fontWeight: FontWeight.w600),
                      ),
                    if (overlay == 'encolada')
                      Text(
                        'Decisión de '
                        '${s.decisionOpResolucion == 'aprobado' ? 'aprobar' : 'rechazar'} '
                        'encolada: se aplicará al sincronizar.'
                        // P-GES-87: la decisión encolada enseña
                        // su método y su destino registrados.
                        '${s.decisionOpResolucion == 'aprobado' && s.metodoOpEtiqueta != null ? ' Método: ${s.metodoOpEtiqueta}.' : ''}'
                        '${s.decisionOpResolucion == 'aprobado' && s.destinoOpEtiqueta != null ? ' Destino: ${s.destinoOpEtiqueta}.' : ''}',
                        style: AppTexto.secundario,
                      ),
                    if (overlay == 'error')
                      Text(
                        'La decisión no pudo subirse'
                        '${(s.motivoOpResolucion ?? '').isNotEmpty ? ': ${s.motivoOpResolucion}' : ''}. '
                        'El motor lo reintenta solo.',
                        // F2G-31: el error con peso de error.
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.errorTexto(context),
                            fontWeight: FontWeight.w600),
                      ),
                    if (overlay == 'rechazada')
                      Text(
                        'El servidor rechazó la decisión'
                        '${(s.motivoOpResolucion ?? '').isNotEmpty ? ': ${s.motivoOpResolucion}' : ''}. '
                        'La solicitud sigue pendiente.',
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.errorTexto(context),
                            fontWeight: FontWeight.w600),
                      ),
                    if (s.creadoEn != null)
                      Text('Pedida el ${fmtFecha(s.creadoEn)}',
                          style: AppTexto.secundario),
                    if (s.destinoEtiqueta != null)
                      Text('Destino: ${s.destinoEtiqueta}',
                          style: AppTexto.secundario),
                    // P-GES-87: la fila RESUELTA muestra el
                    // método registrado junto al destino.
                    if (s.metodoEtiqueta != null)
                      Text('Método: ${s.metodoEtiqueta}',
                          style: AppTexto.secundario),
                    if (s.estado == 'rechazado' &&
                        (s.motivoResolucion ?? '').isNotEmpty)
                      Text('Motivo: «${s.motivoResolucion}»',
                          style: AppTexto.secundario),
                    if (s.resueltoEn != null)
                      Text(
                        'Resuelta el ${fmtFecha(s.resueltoEn)}'
                        '${(s.resueltoPorNombre ?? '').isNotEmpty ? ' por ${s.resueltoPorNombre}' : ''}',
                        style: AppTexto.secundario,
                      ),
                    if (accionable) ...[
                      const SizedBox(height: AppEspacio.md),
                      Wrap(
                        spacing: AppEspacio.sm,
                        runSpacing: AppEspacio.sm,
                        children: [
                          // P-GES-87 (B-10): con una decisión en
                          // curso TODAS las acciones se
                          // deshabilitan, pero solo la fila
                          // afectada enseña el progreso.
                          if (_solicitudActuandoId == s.id)
                            const Padding(
                              padding:
                                  EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                  SizedBox(width: AppEspacio.sm),
                                  Text('Guardando decisión…',
                                      style: AppTexto.secundario),
                                ],
                              ),
                            )
                          else ...[
                            FilledButton.icon(
                              icon: const Icon(Icons.check_rounded,
                                  size: 18),
                              label: const Text('Aprobar'),
                              onPressed:
                                  _actuando ? null : () => _aprobar(s),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.block_rounded,
                                  size: 18),
                              label: const Text('Rechazar'),
                              onPressed:
                                  _actuando ? null : () => _rechazar(s),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
            if (encabezado == null) return tarjetaFila;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                      top: i == 0 ? 0 : AppEspacio.md,
                      bottom: AppEspacio.sm),
                  child: Text(encabezado, style: AppTexto.titulo),
                ),
                tarjetaFila,
              ],
            );
          },
        ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipEstado(String estado) {
    // 1.36 H-B3 (136-812): ChipEstado.semantico de la casa
    // en vez del Container manual con colores *Oscuro.
    return ChipEstado.semantico(
      significado: switch (estado) {
        'aprobado' => SignificadoChip.exito,
        'rechazado' || 'rechazada' => SignificadoChip.error,
        _ => SignificadoChip.alerta,
      },
      texto: switch (estado) {
        'aprobado' => 'Aprobada',
        'rechazado' || 'rechazada' => 'Rechazada',
        _ => 'Pendiente',
      },
    );
  }

  /// 1.39 (Argón M6-02): chip de la op de resolución viva —
  /// la decisión AÚN no es el estado de la solicitud y el
  /// chip lo dice tal cual (nada de «Aprobada» en falso).
  Widget _chipOverlay(SolicitudAdelanto s) {
    return ChipEstado.semantico(
      significado: switch (s.estadoOpResolucion) {
        'rechazada' || 'error' => SignificadoChip.error,
        _ => SignificadoChip.alerta,
      },
      texto: switch (s.estadoOpResolucion) {
        'encolada' => 'Decisión en cola',
        'error' => 'Error al sincronizar',
        'rechazada' => 'Rechazada por el servidor',
        _ => 'Pendiente',
      },
    );
  }
}

/// 1.25 T118 (F2-12): diálogo de aprobación del adelanto como
/// StatefulWidget propio, con DialogoApp y RadioGroup (la API
/// vigente; RadioListTile con groupValue/onChanged quedó
/// deprecada). Conserva el acoplamiento B1: por transferencia
/// el destino es Nómina (el radio «Pendiente a entregar» se
/// deshabilita y el destino vuelve a nómina al elegirla).
/// Devuelve la elección o null si se cancela.
/// 1.49 (A9f-11): el resumen de TRES líneas de la solicitud
/// (nombre, importe y lo que pidió), ÚNICO: lo pintaban
/// copiado los diálogos de aprobar (B-08) y de rechazar
/// (B-09).
class _ResumenSolicitudAdelanto extends StatelessWidget {
  final SolicitudAdelanto solicitud;
  const _ResumenSolicitudAdelanto({required this.solicitud});

  @override
  Widget build(BuildContext context) {
    final s = solicitud;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.entrenadorNombre ?? s.entrenador ?? 'Entrenador',
          style: AppTexto.subtitulo,
        ),
        const SizedBox(height: AppEspacio.xs),
        Text(s.montoLegible ? '${fmtMonto(s.monto)} CUP' : 'Importe sin leer', style: AppTexto.cuerpo),
        if (s.motivo.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.xs),
          Text('Pidió: «${s.motivo}»', style: AppTexto.cuerpo),
        ],
      ],
    );
  }
}

class _DialogoAprobarAdelanto extends StatefulWidget {
  final SolicitudAdelanto solicitud;
  const _DialogoAprobarAdelanto({required this.solicitud});

  @override
  State<_DialogoAprobarAdelanto> createState() =>
      _DialogoAprobarAdelantoState();
}

class _DialogoAprobarAdelantoState
    extends State<_DialogoAprobarAdelanto> {
  // P-GES-87 (A-01): SIN preselección — método y destino
  // nacen en null y «Aprobar» queda deshabilitado hasta que
  // el dueño elige de verdad (antes nacían efectivo/nómina
  // marcados y un toque descuidado aprobaba con el método
  // que no era, que además quedaba registrado).
  String? _metodo;
  String? _destino;

  /// Destino que viajará: el elegido, o el forzado por B1
  /// (transferencia → Nómina) cuando el método es
  /// transferencia. Null mientras falte elegir el método.
  String? get _destinoEfectivo {
    if (_metodo == null) return null;
    if (_metodo == 'transferencia') return 'nomina';
    return _destino;
  }

  bool get _completo => _metodo != null && _destinoEfectivo != null;

  // INTEGRACIÓN 1.48: método con nombre para el onChanged del
  // RadioGroup (la lambda en ternario infería un tipo no
  // asignable a ValueChanged<String?> en este SDK).
  void _alCambiarDestino(String? v) {
    // En transferencia el destino va forzado a Nómina por
    // _destinoEfectivo: el cambio se ignora (antes el
    // RadioGroup recibía onChanged null, pero este SDK lo
    // exige no nulo).
    if (_metodo == 'transferencia') return;
    setState(() => _destino = v);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.solicitud;
    return DialogoApp(
      titulo: 'Aprobar adelanto',
      iconoTitulo: Icons.payments_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // P-GES-87 (B-08): resumen por líneas — nombre,
            // importe SOLO en su línea y lo que pidió.
            _ResumenSolicitudAdelanto(solicitud: s),
            const SizedBox(height: AppEspacio.lg),
            const Text('¿Cómo se paga?',
                style: AppTexto.subtitulo),
            RadioGroup<String>(
              groupValue: _metodo,
              onChanged: (v) => setState(() {
                _metodo = v;
                // B1 + 20×20 T5 · M01-09: el destino ELEGIDO
                // se conserva aunque el método fuerce el
                // efectivo a Nómina — el forzado se nombra
                // (abajo y en el acuse), no se traga el dato
                // de lo que el dueño había elegido.
              }),
              child: const Column(
                children: [
                  RadioListTile<String>(
                    value: 'efectivo',
                    title: Text('Efectivo'),
                    subtitle: Text(
                      'Sale de la caja del turno.',
                      style: AppTexto.secundario,
                    ),
                  ),
                  RadioListTile<String>(
                    value: 'transferencia',
                    title: Text('Transferencia'),
                    subtitle: Text(
                      'Va directo a su cuenta; no descuenta del '
                      'pendiente a entregar.',
                      style: AppTexto.secundario,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppEspacio.md),
            const Text('¿De dónde sale el dinero?',
                style: AppTexto.subtitulo),
            RadioGroup<String>(
              groupValue: _destinoEfectivo,
              onChanged: _alCambiarDestino,
              child: Column(
                children: [
                  const RadioListTile<String>(
                    value: 'nomina',
                    title: Text('Nómina'),
                    subtitle: Text(
                      'Solo descuenta de la nómina del mes.',
                      style: AppTexto.secundario,
                    ),
                  ),
                  RadioListTile<String>(
                    value: 'pendiente',
                    // B1: deshabilitado por transferencia.
                    enabled: _metodo != 'transferencia',
                    title: const Text('Pendiente a entregar'),
                    subtitle: const Text(
                      'Descuenta del pendiente a entregar de su '
                      'gaveta y además aparece en su libro de nómina.',
                      style: AppTexto.secundario,
                    ),
                  ),
                ],
              ),
            ),
            if (_metodo == 'transferencia')
              const Text(
                'Por transferencia el destino es Nómina: el '
                'pendiente a entregar es efectivo en mano.',
                style: AppTexto.secundario,
              ),
            if (!_completo)
              const Padding(
                padding: EdgeInsets.only(top: AppEspacio.sm),
                child: Text(
                  'Elige el método (y el destino en efectivo) '
                  'para poder aprobar: lo elegido queda '
                  'registrado en la solicitud.',
                  style: AppTexto.secundario,
                ),
              ),
          ],
        ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          // P-GES-87: deshabilitado hasta elegir método y
          // destino — nada de aprobar con valores de fábrica.
          onPressed: _completo
              ? () => Navigator.of(context).pop((
                    metodo: _metodo!,
                    // M01-09: viaja el destino ELEGIDO; el
                    // llamador (y el servicio) aplican el
                    // forzado de B1 nombrándolo.
                    destino: _destino ?? _destinoEfectivo!,
                  ))
              : null,
          child: const Text('Aprobar'),
        ),
      ],
    );
  }
}

/// F2-12: diálogo de rechazo como StatefulWidget propio: posee
/// y dispone el controlador del motivo (antes quedaba sin
/// disponer). Devuelve el motivo (puede ir vacío: el llamador
/// exige que no lo sea) o null si se cancela.
class _DialogoRechazarAdelanto extends StatefulWidget {
  // P-GES-87 (B-09): el diálogo recibe la solicitud para
  // enseñarla delante mientras se decide el rechazo.
  final SolicitudAdelanto solicitud;
  const _DialogoRechazarAdelanto({required this.solicitud});

  @override
  State<_DialogoRechazarAdelanto> createState() =>
      _DialogoRechazarAdelantoState();
}

class _DialogoRechazarAdelantoState
    extends State<_DialogoRechazarAdelanto> {
  final _motivoCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _motivoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.solicitud;
    return DialogoApp(
      titulo: 'Rechazar solicitud',
      iconoTitulo: Icons.block_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // P-GES-87 (B-09): el mismo resumen del diálogo de
          // aprobación — la solicitud DELANTE al rechazar.
          _ResumenSolicitudAdelanto(solicitud: s),
          const SizedBox(height: AppEspacio.lg),
          TextField(
            controller: _motivoCtrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Motivo del rechazo',
              border: const OutlineInputBorder(),
              // 1.36 H-B1 (136-321): el motivo es
              // obligatorio y su falta se dice DENTRO (antes
              // el llamador descartaba el vacío en silencio).
              errorText: _error,
            ),
            maxLength: 120,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final t = _motivoCtrl.text.trim();
            if (t.isEmpty) {
              setState(() =>
                  _error = 'El motivo del rechazo es obligatorio.');
              return;
            }
            Navigator.of(context).pop(t);
          },
          child: const Text('Rechazar'),
        ),
      ],
    );
  }
}
