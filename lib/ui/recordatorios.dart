/// Pantalla G2 (1.11.0): recordatorios automáticos.
///
/// - Arriba: los vencidos HOY, con su estado (ya disparado / puedo
///   disparar / lo dispara el dueño). Disparar escribe el log
///   anti-duplicado; un masivo solo se dispara en el teléfono del
///   dueño (los demás lo ven como «lo dispara el dueño»).
/// - Abajo: las configuraciones, con crear / activar / eliminar.
///   Un entrenador solo puede crear «solo para mí» (el selector de
///   alcance no le ofrece «todos»); solo el dueño toca los de otros.
library;

import '../app_log.dart';
import '../errores_sync.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth.dart';
import '../localdb.dart';
import '../negocio.dart'
    show
        fmtFecha,
        mensajeWaRecordatorio,
        telefonoEfectivoWa,
        urlWaRecordatorio;
import '../notificaciones_recordatorios.dart';
import '../recordatorios.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'ficha.dart';

class RecordatoriosScreen extends StatefulWidget {
  const RecordatoriosScreen({super.key});
  @override
  State<RecordatoriosScreen> createState() => _RecordatoriosScreenState();
}

class _RecordatoriosScreenState extends State<RecordatoriosScreen>
    with WidgetsBindingObserver {
  bool _cargando = true;
  bool _falloCarga = false;
  bool _empujePendiente = false;
  List<RecordatorioDebido> _debidos = [];
  List<Map<String, dynamic>> _configs = [];

  /// P-GES-66: generación de carga — una respuesta vieja
  /// no pisa la foto de una carga más nueva (la secuencia
  /// de _cargar no tenía guarda y dos refrescos solapados
  /// podían dejar pintada la lista anterior).
  int _genCarga = 0;

  /// 1.29 (Oleada 4, FB-10): fila del espejo de cada cliente
  /// con debido hoy (para su teléfono efectivo y el mensaje
  /// según su estado). Se carga con la pantalla: pintar no
  /// espera ninguna red.
  Map<int, Map<String, dynamic>> _clientesDebidos = {};

  /// 1.29 (Oleada 4, FB-13): hora vigente de los avisos
  /// automáticos (la lee el servicio de su meta).
  int _horaAvisos = 8;

  /// P-GES-66: HH:MM por el formateador único.
  String get _horaAvisosTxt => formatoHoraAvisos(_horaAvisos);

  /// 1.22 R-9: permiso de notificaciones denegado (las
  /// alarmas se programan pero Android no las muestra).
  bool _sinPermisoNotif = false;

  /// 1.36 H-C3 (136-989, GF-021): el permiso no se pudo
  /// COMPROBAR (canal roto): aviso no bloqueante con
  /// reintento, distinto del denegado.
  bool _permisoDesconocido = false;

  bool get _soyDueno => AuthService().isOwner;
  int? get _yo => AuthService().telegramId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cargar();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// P-GES-66: al volver a primer plano se RE-COMPRUEBA el
  /// permiso (pudo cambiar en Ajustes mientras la app
  /// estaba detrás) con un refresco silencioso que
  /// conserva la lista pintada.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_cargar(silencioso: true));
    }
  }

  /// P-GES-66: [silencioso] = refresco que conserva la
  /// lista (no vuelve al spinner ni vacía lo pintado si la
  /// lectura falla: el error solo se declara en la carga
  /// inicial).
  Future<void> _cargar({bool silencioso = false}) async {
    final gen = ++_genCarga;
    if (!silencioso) setState(() => _cargando = true);
    try {
      final debidos =
          await RecordatoriosService.instance.debidosHoy();
      final configs = await LocalDb.instance.listarRecordatorios();
      // Corrección panel 1.11 (MEDIO): los «solo_mio» de otros
      // creadores NO se listan aquí (debidosHoy ya los filtraba;
      // esta lista no). Sin filtro, un entrenador veía títulos,
      // tipos y estado privados ajenos con botones pausar/eliminar.
      final visibles = configs
          .where((c) =>
              '${c['alcance']}' != 'solo_mio' ||
              _soyDueno ||
              c['creado_por'] == _yo)
          .toList();
      // Yunque B (YB-TRA-06): la tarjeta sale si el permiso
      // está denegado AHORA (triestado: el canal roto ya no
      // se funde con «hay permiso») o si quedó la señal
      // persistente de denegación de la última sincronización.
      // P-GES-66: el estado se lee como ENUM cerrado.
      final permiso = await AvisosRecordatorios.estadoPermisoEnum();
      final denegadoPersistente =
          await AvisosRecordatorios.permisoDenegadoPersistente();
      // 1.29 (FB-10): filas de los clientes debidos, del
      // espejo local (sin red): su teléfono efectivo decide
      // si la tarjeta ofrece «WhatsApp».
      final clientesDebidos = <int, Map<String, dynamic>>{};
      final idsDebidos = <int>{
        for (final d in debidos)
          if (d.clienteId != null) d.clienteId!,
      };
      if (idsDebidos.isNotEmpty) {
        // 1.49 (A10-03·j): solo las filas de los debidos,
        // por id indexado — antes se materializaba el
        // espejo completo de clientes en cada carga (la
        // pantalla se recarga al volver a primer plano)
        // para quedarse con unos pocos. El mapa resultante
        // es el mismo: mirrorPorIds decodifica igual.
        final filas = await LocalDb.instance
            .mirrorPorIds('clientes', idsDebidos.toList());
        for (final c in filas) {
          final id = (c['id'] as num?)?.toInt();
          if (id != null) clientesDebidos[id] = c;
        }
      }
      final hora = await AvisosRecordatorios.horaAvisos();
      // (1.36 H-B4 136-984) señal del último empuje tras
      // mutar: si falló, la pantalla lo dice.
      final empujeFallo = await LocalDb.instance
              .getMeta(kMetaRecordatoriosPushFallo) ==
          '1';
      // P-GES-66: si una carga más nueva ya aterrizó, esta
      // respuesta vieja se descarta entera.
      if (mounted && gen == _genCarga) {
        setState(() {
          _debidos = debidos;
          _configs = visibles;
          _clientesDebidos = clientesDebidos;
          _horaAvisos = hora;
          _sinPermisoNotif =
              permiso == PermisoNotif.denegado || denegadoPersistente;
          _permisoDesconocido = permiso == PermisoNotif.desconocido;
          _empujePendiente = empujeFallo;
          _cargando = false;
          _falloCarga = false;
        });
      }
    } catch (e) {
      // (1.36 H-B4 136-977) el fallo se VE con reintento;
      // la lista vieja/vacía no se presenta como normal.
      // P-GES-66: en un refresco SILENCIOSO la lista buena
      // se conserva (el fallo no la sustituye por el error).
      AppLog.error('ui', 'recordatorios_carga_fallo', d: '$e');
      if (mounted && gen == _genCarga) {
        setState(() {
          _cargando = false;
          if (!silencioso) _falloCarga = true;
        });
      }
    }
  }

  /// P-GES-66: «Comprobar» el permiso — re-lee SOLO el
  /// estado del permiso (enum cerrado) y repinta las
  /// tarjetas de permiso, sin recargar toda la pantalla.
  Future<void> _comprobarPermiso() async {
    final permiso = await AvisosRecordatorios.estadoPermisoEnum();
    final denegadoPersistente =
        await AvisosRecordatorios.permisoDenegadoPersistente();
    if (!mounted) return;
    setState(() {
      _sinPermisoNotif =
          permiso == PermisoNotif.denegado || denegadoPersistente;
      _permisoDesconocido = permiso == PermisoNotif.desconocido;
    });
    mostrarSnack(
      context,
      switch (permiso) {
        PermisoNotif.concedido => 'Permiso de notificaciones: concedido.',
        PermisoNotif.denegado => 'Permiso de notificaciones: denegado.',
        PermisoNotif.desconocido =>
          'El permiso sigue sin poderse comprobar.',
      },
      significado: permiso == PermisoNotif.denegado
          ? SignificadoChip.alerta
          : SignificadoChip.info,
    );
  }

  /// 1.28 (M5-A6/R1M5-H1): ¿puede ESTA sesión pausar o
  /// eliminar esta configuración? Espejo de los guardas
  /// del servicio (que siguen siendo el cinturón): el
  /// dueño, todo; el entrenador, solo sus «solo para
  /// mí». Sin permiso, la tarjeta enseña «Solo el dueño»
  /// en vez de botones que al tocarlos no hacían nada
  /// visible (el servicio lanzaba y nadie lo contaba).
  bool _puedoGestionar(Map<String, dynamic> c) {
    if (_soyDueno) return true;
    if ('${c['alcance']}' != 'solo_mio') return false;
    return c['creado_por'] == _yo;
  }

  // 1.50 (A10-22·j): disparos en curso por recordatorio —
  // guardia anti-doble-toque que se suelta SIEMPRE en
  // finally (un fallo a mitad no deja el botón muerto).
  final Set<String> _disparosEnCurso = {};

  Future<void> _disparar(RecordatorioDebido d) async {
    final clave = '${d.recordatorioId}|${d.targetKey}|${d.fechaHabana}';
    if (!_disparosEnCurso.add(clave)) return;
    try {
      final ok = await RecordatoriosService.instance.disparar(d);
      if (ok) {
        // 23/25: ya se atendió hoy: cancelar su aviso programado.
        unawaited(AvisosRecordatorios.cancelarAviso(d));
      }
      if (!mounted) return;
      mostrarSnack(context, ok
              ? 'Recordatorio marcado como disparado hoy'
              : 'Ya estaba disparado hoy');
      await _cargar();
    } finally {
      _disparosEnCurso.remove(clave);
    }
  }

  /// 1.29 (Oleada 4, FB-10): avisar por WhatsApp desde la
  /// tarjeta del debido. Abre wa.me con el teléfono efectivo
  /// del cliente (FB-01) y el mensaje de la casa según su
  /// estado o su cumpleaños. NO marca el recordatorio como
  /// atendido: abrir el chat no prueba que el mensaje se
  /// enviara — el debido sigue pendiente al volver, y
  /// «Disparar» sigue siendo el gesto que lo asienta.
  Future<void> _avisarWhatsApp(RecordatorioDebido d) async {
    final cliente =
        d.clienteId != null ? _clientesDebidos[d.clienteId] : null;
    if (cliente == null) return;
    final tel = telefonoEfectivoWa(cliente);
    if (tel.isEmpty) return;
    final mensaje = mensajeWaRecordatorio(
      tipo: d.tipo,
      cliente: cliente,
      nombre: d.clienteNombre ?? '${cliente['nombre'] ?? ''}',
    );
    final uri = Uri.parse(urlWaRecordatorio(tel, mensaje));
    var abierto = false;
    try {
      abierto = await launchUrl(uri,
          mode: LaunchMode.externalApplication);
    } catch (_) {
      abierto = false;
    }
    if (!abierto && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp',
          significado: SignificadoChip.error);
    }
  }

  /// 1.29 (Oleada 4, FB-13): el dueño elige la hora de los
  /// avisos automáticos; el servicio la persiste y
  /// reprograma las alarmas vigentes con la hora nueva.
  Future<void> _cambiarHoraAvisos() async {
    final elegida = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _horaAvisos, minute: 0),
      helpText: 'Hora de los avisos automáticos',
    );
    if (elegida == null || !mounted) return;
    // A10-22·j: la hora se GUARDA y se pinta aunque la
    // programación de notificaciones falle — un aviso
    // claro y único lo cuenta, sin bloquear el guardado.
    var programadas = true;
    try {
      await AvisosRecordatorios.fijarHoraAvisos(elegida.hour);
    } catch (e) {
      programadas = false;
      AppLog.error('recordatorios', 'fijar_hora_fallo', d: '$e');
    }
    if (!mounted) return;
    setState(() => _horaAvisos = elegida.hour);
    mostrarSnack(
        context,
        programadas
            ? 'Avisos automáticos a las $_horaAvisosTxt'
            : 'Hora guardada (${_horaAvisosTxt}), pero las '
                'notificaciones no se pudieron programar. '
                'Revísalas en Ajustes del sistema.',
        significado:
            programadas ? SignificadoChip.info : SignificadoChip.alerta);
  }

  /// Tarjeta de un debido de hoy. 1.29 (Oleada 4, FB-10):
  /// junto a la acción de siempre («Disparar» o «Ver
  /// ficha»), la tarjeta ofrece «WhatsApp» cuando el cliente
  /// tiene teléfono válido — avisar NO asienta el debido.
  /// A10-11·j: la resolución del debido (cliente, teléfono
  /// efectivo y sufijo de estado) vive en un solo sitio —
  /// la tarjeta y su detalle la comparten.
  Map<String, dynamic>? _clienteDebido(RecordatorioDebido d) =>
      d.clienteId != null ? _clientesDebidos[d.clienteId] : null;

  String _sufijoEstadoDebido(RecordatorioDebido d) =>
      '${d.yaDisparado ? ' · ya disparado hoy' : ''}'
      '${!d.yaDisparado && !d.puedoDisparar ? ' · lo dispara el dueño' : ''}';

  Widget _tarjetaDebido(RecordatorioDebido d) {
    final cliente = _clienteDebido(d);
    final telWa = cliente != null ? telefonoEfectivoWa(cliente) : '';
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            // P-GES-66: el debido es ACCIONABLE — tocarlo abre
            // su detalle con la vista previa del mensaje ANTES
            // de enviar nada.
            onTap: () => _abrirDetalleDebido(d),
            leading: Icon(
                d.yaDisparado
                    ? Icons.check_circle_rounded
                    : Icons.notifications_rounded,
                color: d.yaDisparado
                    ? AppColores.exito
                    : AppColores.naranja),
            // F2G-29: la PERSONA es el título de la tarjeta;
            // el motivo del aviso baja al subtítulo.
            title: Text(d.clienteNombre ?? d.titulo,
                style: AppTexto.cuerpo),
            subtitle: Text(
                '${d.titulo} · ${_tipoLegible(d.tipo)}'
                '${_sufijoEstadoDebido(d)}',
                style: AppTexto.secundario),
          ),
          // F2G-29: las acciones en su propia fila inferior a
          // todo ancho — «Disparar», la que asienta sobre el
          // servidor, pesa como acción principal frente a
          // WhatsApp / Ver ficha.
          Row(
            children: [
              if (telWa.isNotEmpty)
                // 1.36 H-C3 (136-983, GF-014): la acción lo
                // aclara — abrir el chat NO marca el aviso;
                // asentar es «Disparar».
                Tooltip(
                  message: 'Abre el chat: no marca el aviso; '
                      'usa «Disparar» para asentarlo',
                  child: TextButton(
                    onPressed: () => _avisarWhatsApp(d),
                    child: const Text('WhatsApp'),
                  ),
                ),
              if (d.clienteId != null)
                TextButton(
                    onPressed: () => Navigator.push(
                        context,
                        RutaIron(
                            builder: (_) =>
                                FichaScreen(clienteId: d.clienteId!))),
                    child: const Text('Ver ficha')),
              const Spacer(),
              if (d.puedoDisparar)
                FilledButton(
                    onPressed: () => _disparar(d),
                    child: const Text('Disparar')),
            ],
          ),
        ],
      ),
    );
  }

  /// P-GES-66: el detalle de un debido — qué es, para
  /// quién, su estado de hoy y la VISTA PREVIA del mensaje
  /// de WhatsApp tal como saldría, antes de enviar. Las
  /// acciones (WhatsApp / Disparar / Ver ficha) viven aquí
  /// además de en la fila.
  void _abrirDetalleDebido(RecordatorioDebido d) {
    final cliente = _clienteDebido(d);
    final telWa = cliente != null ? telefonoEfectivoWa(cliente) : '';
    final mensaje = cliente != null
        ? mensajeWaRecordatorio(
            tipo: d.tipo,
            cliente: cliente,
            nombre: d.clienteNombre ?? '${cliente['nombre'] ?? ''}',
          )
        : null;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppEspacio.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(d.titulo, style: AppTexto.titulo),
              const SizedBox(height: AppEspacio.sm),
              Text(
                  '${_tipoLegible(d.tipo)} · '
                  '${d.clienteNombre ?? d.targetKey}'
                  '${_sufijoEstadoDebido(d)}',
                  style: AppTexto.cuerpo),
              if (mensaje != null) ...[
                const SizedBox(height: AppEspacio.md),
                const Text('Mensaje que saldría:',
                    style: AppTexto.etiqueta),
                const SizedBox(height: AppEspacio.xs),
                Text(mensaje, style: AppTexto.secundario),
              ],
              const SizedBox(height: AppEspacio.lg),
              Wrap(
                spacing: AppEspacio.sm,
                children: [
                  if (telWa.isNotEmpty)
                    FilledButton.icon(
                      icon: const Icon(Icons.chat_rounded, size: 18),
                      label: const Text('WhatsApp'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _avisarWhatsApp(d);
                      },
                    ),
                  if (d.puedoDisparar)
                    OutlinedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _disparar(d);
                      },
                      child: const Text('Disparar'),
                    ),
                  if (d.clienteId != null)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                            context,
                            RutaIron(
                                builder: (_) => FichaScreen(
                                    clienteId: d.clienteId!)));
                      },
                      child: const Text('Ver ficha'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 1.28 (M5-B3): el estado legible de la config: la
  /// pausa CON FECHA se nombra con su último día («en
  /// pausa hasta el…»); vencida la fecha, vuelve a
  /// «activo» sin tocar nada (la reactivación es por
  /// lectura, no por escritura).
  String _estadoLegible(Map<String, dynamic> c, {String? hoy}) {
    if ((c['activa'] as num?)?.toInt() != 1) return 'pausado';
    if (recordatorioEnPausaConFecha(c, hoy ?? hoyHabanaIso())) {
      final hasta = '${c['pausada_hasta']}';
      return 'en pausa hasta el '
          '${fmtFecha(hasta.length >= 10 ? hasta.substring(0, 10) : hasta)}';
    }
    return 'activo';
  }

  /// 1.28 (M5-B3): conmutar la pausa. Activo sin pausa →
  /// elegir el alcance (con fecha o sin fecha); en pausa
  /// con fecha → reanudar ahora; pausado sin fecha →
  /// reactivar. Los rechazos del servicio se avisan, como
  /// en el resto de la pantalla (M5-A6).
  Future<void> _conmutarPausa(Map<String, dynamic> c) async {
    final id = '${c['id']}';
    final activa = (c['activa'] as num?)?.toInt() == 1;
    try {
      if (!activa) {
        await RecordatoriosService.instance.cambiarActiva(id, true);
      } else if (recordatorioEnPausaConFecha(c, hoyHabanaIso())) {
        await RecordatoriosService.instance.pausarHasta(id, null);
        if (mounted) mostrarSnack(context, 'Recordatorio reanudado');
      } else {
        final hasta = await _elegirPausa();
        if (hasta == null) return; // canceló el diálogo
        if (hasta.isEmpty) {
          await RecordatoriosService.instance.cambiarActiva(id, false);
        } else {
          await RecordatoriosService.instance.pausarHasta(id, hasta);
          if (mounted) {
            mostrarSnack(context,
                'En pausa hasta el ${fmtFecha(hasta)}; se reactiva solo');
          }
        }
      }
    } catch (e) {
      if (mounted) {
        mostrarSnack(
            context, mensajeErrorAmable(e),
            significado: SignificadoChip.error);
      }
      return;
    }
    await _cargar();
  }

  /// Diálogo de alcance de la pausa: devuelve la fecha ISO
  /// del ÚLTIMO día de pausa, '' para la pausa sin fecha
  /// de siempre, o null si se cancela. La aritmética de
  /// calendario va en UTC (regla de la casa).
  Future<String?> _elegirPausa() {
    String sumar(int dias) {
      final hoy = hoyHabanaIso();
      final p = hoy.split('-');
      final d = DateTime.utc(
              int.parse(p[0]), int.parse(p[1]), int.parse(p[2]))
          .add(Duration(days: dias));
      String dos(int n) => n.toString().padLeft(2, '0');
      return '${d.year}-${dos(d.month)}-${dos(d.day)}';
    }

    return showDialog<String>(
      context: context,
      builder: (ctx) {
        Widget opcion(String titulo, String detalle, String valor) {
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(titulo, style: AppTexto.cuerpo),
            subtitle: Text(detalle, style: AppTexto.secundario),
            onTap: () => Navigator.of(ctx).pop(valor),
          );
        }

        return DialogoApp(
          titulo: 'Pausar recordatorio',
          iconoTitulo: Icons.pause_circle_outline_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // La fecha elegida es el ÚLTIMO día de
              // pausa: la opción y el subtítulo de la
              // lista («en pausa hasta el…») dicen lo
              // mismo.
              opcion('Hasta mañana',
                  'Hoy y mañana no dispara; vuelve solo '
                      'pasado mañana.',
                  sumar(1)),
              opcion('7 días',
                  'Vuelve solo el ${fmtFecha(sumar(8))}.',
                  sumar(7)),
              opcion('Sin fecha',
                  'Pausado hasta que lo reactives a mano.', ''),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
          ],
        );
      },
    );
  }

  // 1.25 T122 (F6-05/F6-18): los subtítulos enseñaban el
  // enum crudo («personalizado · solo_mio · …»).
  String _tipoLegible(String tipo) =>
      const {
        'vencimiento': 'Vencimiento',
        'cumpleanos': 'Cumpleaños',
        'personalizado': 'Personalizado',
      }[tipo] ??
      // 1.36 H-C2 (136-981): un valor imprevisto se
      // dice «desconocido», no se pinta crudo.
      'desconocido';

  String _alcanceLegible(String alcance) =>
      const {
        'solo_mio': 'solo para mí',
        'todos': 'para todos',
      }[alcance] ??
      'desconocido';

  Future<void> _crear() async {
    // 1.29 (Oleada 4, barrido): el formulario vive en un
    // StatefulWidget dueño de su controlador (antes se
    // creaba en este método y se disponía al resolver el
    // showDialog, con la animación de salida aún
    // reconstruyendo el campo: el defecto D-B1-08).
    // P-GES-66: el formulario NO se cierra hasta guardar —
    // el guardado corre DENTRO del diálogo (alGuardar): si
    // el servicio rechaza, el error se enseña en el propio
    // formulario con lo tecleado intacto, en vez de cerrar
    // y perderlo con un snack.
    final hecho = await showDialog<bool>(
      context: context,
      builder: (_) => _DialogoCrearRecordatorio(
        esDueno: _soyDueno,
        alGuardar: (datos) async {
          try {
            await RecordatoriosService.instance.crear(
              titulo: datos.titulo,
              tipo: datos.tipo,
              alcance: _soyDueno ? datos.alcance : 'solo_mio',
              diasAnticipacion: datos.dias,
              fechaFija: datos.fechaFija,
              frecuencia: datos.frecuencia,
            );
            return null;
          } catch (e) {
            return mensajeErrorAmable(e);
          }
        },
      ),
    );
    if (hecho == true) await _cargar();
  }

  @override
  Widget build(BuildContext context) {
    // A10-04·j: el «hoy» de Habana se calcula UNA vez por
    // build y se pasa a los helpers de la tarjeta de
    // configuración (antes se recalculaba por fila y botón).
    final hoyIso = hoyHabanaIso();
    return Scaffold(
      appBar: appBarIron( 'Recordatorios automáticos'),
      floatingActionButton: FloatingActionButton(
        // F2G-29: el FAB se nombra (tooltip) como toda acción.
        tooltip: 'Crear recordatorio',
        onPressed: _crear,
        child: const Icon(Icons.add_rounded),
      ),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando recordatorios…')
          : _falloCarga
              ? EstadoError(
                  titulo: 'No se pudieron cargar los recordatorios',
                  detalle: 'La lectura falló en este teléfono. '
                      'Reinténtalo.',
                  onReintentar: _cargar,
                )
              : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                if (_empujePendiente) ...[
                  Tarjeta(
                    child: Row(
                      children: [
                        const Icon(Icons.cloud_upload_rounded,
                            color: AppColores.alerta),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Hay cambios de recordatorios '
                            'pendientes de subir: se enviarán '
                            'al sincronizar.',
                            style: AppTexto.secundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // 1.22 R-9: sin permiso, los avisos de las
                // 08:00 nunca se ven: avisar aquí, donde se
                // gestionan, con salto directo a Ajustes.
                // F2G-29: como máximo UNA tarjeta de aviso
                // antes de «Hoy» — la de mayor prioridad; las
                // demás esperan a que esa se resuelva.
                if (_sinPermisoNotif && !_empujePendiente) ...[
                  Tarjeta(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                          Icons.notifications_off_rounded,
                          color: AppColores.alerta),
                      title: const Text(
                          'Sin permiso de notificaciones',
                          style: AppTexto.cuerpo),
                      subtitle: Text(
                          'Los avisos automáticos ($_horaAvisosTxt) '
                          'no se verán en este teléfono hasta '
                          'activarlo.',
                          style: AppTexto.secundario),
                      trailing: TextButton(
                        onPressed: () => unawaited(AvisosRecordatorios
                            .abrirAjustesNotificaciones()),
                        child: const Text('Ajustes'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // 1.25 T122 (F6-18): sin nada hoy NI
                // configurado, un solo EstadoVacio de
                // pantalla en vez de dos textos planos.
                // 1.36 H-C3 (136-989, GF-021): permiso no
                // comprobado: aviso NO bloqueante con
                // reintento (no es un denegado).
                if (_permisoDesconocido &&
                    !_sinPermisoNotif &&
                    !_empujePendiente) ...[
                  Tarjeta(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                          Icons.notifications_rounded,
                          color: AppColores.naranja),
                      title: const Text(
                          'Permiso de avisos sin comprobar',
                          style: AppTexto.cuerpo),
                      subtitle: const Text(
                          'No se pudo comprobar el permiso de '
                          'notificaciones en este teléfono; los '
                          'avisos podrían no verse.',
                          style: AppTexto.secundario),
                      trailing: TextButton(
                        // P-GES-66: «Comprobar» re-lee el
                        // permiso en el acto (enum cerrado).
                        onPressed: _comprobarPermiso,
                        child: const Text('Comprobar'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_debidos.isEmpty && _configs.isEmpty)
                  const EstadoVacio(
                    icono: Icons.notifications_rounded,
                    titulo: 'Sin recordatorios',
                    subtitulo: 'Nada vence hoy y aún no hay '
                        'recordatorios configurados. Crea el '
                        'primero con el botón +.',
                  )
                else ...[
                // DES-TU-03 (1.38, regla 4 de Jc): la
                // sección «Hoy» solo aparece si vence algo
                // hoy; el rótulo con su «Nada vence hoy.»
                // era un reporte en cero permanente.
                if (_debidos.isNotEmpty) ...[
                  const Text('Hoy', style: AppTexto.titulo),
                  const SizedBox(height: 4),
                  for (final d in _debidos) _tarjetaDebido(d),
                  const SizedBox(height: 20),
                ],
                // 1.29 (Oleada 4, FB-13): la hora de los avisos
                // automáticos, elegible por el dueño.
                if (_soyDueno) ...[
                  Tarjeta(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.schedule_rounded,
                          color: AppColores.naranja),
                      title: const Text('Hora de los avisos',
                          style: AppTexto.cuerpo),
                      subtitle: Text(
                          // P-GES-66: la hora se rotula como
                          // la de ESTE teléfono, en HH:MM.
                          'Los avisos automáticos suenan a las '
                          '$_horaAvisosTxt en este teléfono',
                          style: AppTexto.secundario),
                      trailing: TextButton(
                        onPressed: _cambiarHoraAvisos,
                        child: const Text('Cambiar'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
                // DES-TU-03: sin configuraciones, la sección
                // tampoco se pinta (el vacío total ya lo dice
                // el EstadoVacio de arriba).
                if (_configs.isNotEmpty) ...[
                // F2G-29: el dueño también ve los de otros
                // creadores (alcance no «solo_mio» ajeno
                // filtrado): el rótulo lo dice.
                Text(
                    _soyDueno
                        ? 'Recordatorios (también los de otros)'
                        : 'Mis recordatorios',
                    style: AppTexto.titulo),
                const SizedBox(height: 4),
                  for (final c in _configs)
                    Tarjeta(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${c['titulo']}',
                            style: AppTexto.cuerpo),
                        subtitle: Text(
                            '${_tipoLegible('${c['tipo']}')} · '
                            '${_alcanceLegible('${c['alcance']}')} · '
                            '${_estadoLegible(c, hoy: hoyIso)}'
                            '${'${c['frecuencia'] ?? 'ninguna'}' == 'semanal' ? ' · cada semana' : '${c['frecuencia'] ?? 'ninguna'}' == 'mensual' ? ' · cada mes' : ''}',
                            style: AppTexto.secundario),
                        // 1.28 (M5-A6/R1M5-H1): sin permiso
                        // de gestión, etiqueta en vez de
                        // botones mudos; con permiso, los
                        // handlers avisan si el servicio
                        // rechaza (defensa en profundidad).
                        trailing: !_puedoGestionar(c)
                            ? Text('Solo el dueño',
                                // F2G-29: la razón con peso de
                                // razón, no el texto más débil.
                                style: AppTexto.secundario.copyWith(
                                    fontWeight: FontWeight.w600))
                            : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              // 136-981: tooltip según la
                              // acción real del botón.
                              tooltip: (c['activa'] as num?)?.toInt() ==
                                          1 &&
                                      !recordatorioEnPausaConFecha(
                                          c, hoyIso)
                                  ? 'Pausar'
                                  : 'Reanudar',
                              icon: Icon(
                                  (c['activa'] as num?)?.toInt() == 1 &&
                                          !recordatorioEnPausaConFecha(
                                              c, hoyIso)
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 20),
                              onPressed: () => _conmutarPausa(c),
                            ),
                            IconButton(
                              tooltip: 'Eliminar recordatorio',
                              icon: const Icon(Icons.delete_outline_rounded,
                                  size: 20),
                              onPressed: () async {
                                // F6-18: borrar pedía cero
                                // confirmación; ahora sí.
                                final seguro =
                                    await DialogoApp.confirmar(
                                  context,
                                  titulo: 'Eliminar recordatorio',
                                  mensaje: 'Se elimina '
                                      '«${c['titulo']}» y deja de '
                                      'dispararse. No se puede '
                                      'deshacer.',
                                  aceptar: 'Eliminar',
                                  peligro: true,
                                );
                                if (!seguro) return;
                                try {
                                  await RecordatoriosService.instance
                                      .eliminar('${c['id']}');
                                } catch (e) {
                                  if (mounted) {
                                    mostrarSnack(
                                        context,
                                        mensajeErrorAmable(e),
                                        significado:
                                            SignificadoChip.error);
                                  }
                                  return;
                                }
                                await _cargar();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
                ],
                // F2G-29: hueco final para que el FAB no tape
                // la última tarjeta.
                const SizedBox(height: 72),
              ],
            ),
    );
  }
}

/// 1.29 (Oleada 4, barrido de diálogos): formulario de
/// «Nuevo recordatorio» como StatefulWidget DUEÑO de su
/// TextEditingController, dispuesto en dispose() — el
/// patrón de la casa. Antes el controlador se creaba en el
/// método `_crear` y se disponía nada más resolver el
/// showDialog, mientras la animación de salida seguía
/// reconstruyendo el campo (defecto D-B1-08 de la Oleada 3).
/// Devuelve los datos del formulario por Navigator.pop.
/// Datos del formulario de recordatorio (crear; el mismo
/// formulario es la única vía de alta de la pantalla).
typedef DatosRecordatorioForm = ({
  String titulo,
  String tipo,
  String alcance,
  int dias,
  String? fechaFija,
  String frecuencia,
});

class _DialogoCrearRecordatorio extends StatefulWidget {
  const _DialogoCrearRecordatorio({
    required this.esDueno,
    required this.alGuardar,
  });

  final bool esDueno;

  /// P-GES-66: guarda y devuelve el error en llano (null =
  /// guardado). El diálogo solo se cierra cuando esto
  /// devuelve null.
  final Future<String?> Function(DatosRecordatorioForm datos) alGuardar;

  @override
  State<_DialogoCrearRecordatorio> createState() =>
      _DialogoCrearRecordatorioState();
}

class _DialogoCrearRecordatorioState
    extends State<_DialogoCrearRecordatorio> {
  final _tituloCtrl = TextEditingController();
  String _tipo = 'vencimiento';
  String _alcance = 'solo_mio';
  int _dias = 3;
  String _frecuencia = 'ninguna';
  // 1.25 T122 (F6-18): la fecha personalizada se ELIGE con
  // el selector del sistema, no se teclea como texto
  // YYYY-MM-DD (que fallaba por formato).
  String _fechaSel = hoyHabanaIso();
  // P-GES-66: guardando / error del guardado, dentro del
  // formulario.
  bool _guardando = false;
  String? _errorGuardado;

  @override
  void dispose() {
    _tituloCtrl.dispose();
    super.dispose();
  }

  Future<void> _crear() async {
    if (_guardando) return;
    setState(() {
      _guardando = true;
      _errorGuardado = null;
    });
    final error = await widget.alGuardar((
      titulo: _tituloCtrl.text.trim(),
      tipo: _tipo,
      alcance: _alcance,
      dias: _dias,
      fechaFija: _tipo == 'personalizado' ? _fechaSel : null,
      frecuencia: _tipo == 'personalizado' ? _frecuencia : 'ninguna',
    ));
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
      return;
    }
    // El formulario NO se cierra: el error queda dentro,
    // con lo tecleado intacto.
    setState(() {
      _guardando = false;
      _errorGuardado = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Nuevo recordatorio',
      iconoTitulo: Icons.notifications_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
                controller: _tituloCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                    labelText: 'Título (p. ej. «Vence esta semana»)')),
            const SizedBox(height: 8),
            SelectorIron<String>(
              valor: _tipo,
              tituloPanel: 'Tipo de recordatorio',
              opciones: const [
                OpcionSelector('vencimiento', 'Vencimiento'),
                OpcionSelector('cumpleanos', 'Cumpleaños'),
                OpcionSelector('personalizado', 'Personalizado'),
              ],
              alCambiar: (v) =>
                  setState(() => _tipo = v ?? 'vencimiento'),
            ),
            if (widget.esDueno) ...[
              const SizedBox(height: 8),
              SelectorIron<String>(
                valor: _alcance,
                tituloPanel: 'Alcance',
                opciones: const [
                  OpcionSelector('solo_mio', 'Solo para mí'),
                  OpcionSelector('todos', 'Para todos (masivo)'),
                ],
                alCambiar: (v) =>
                    setState(() => _alcance = v ?? 'solo_mio'),
              ),
              const Text(
                // 1.36 H-C2 (136-979): lo que el sistema
                // asienta de verdad (recordatorios.dart):
                // en los demás teléfonos el debido queda
                // «lo dispara el dueño», no «ya disparado».
                'Masivo: solo se dispara en tu teléfono; en los '
                'demás aparece como «lo dispara el dueño» hasta '
                'que lo dispares.',
                style: AppTexto.secundario,
              ),
            ] else
              const Text(
                'Como entrenador, tus recordatorios son solo para ti.',
                style: AppTexto.secundario,
              ),
            const SizedBox(height: 8),
            // Argón P2#15: el slider de días solo tiene sentido
            // para vencimiento/cumpleaños; el personalizado usa
            // fecha fija.
            if (_tipo != 'personalizado') ...[
              Text(_tipo == 'cumpleanos'
                  ? 'Días de anticipación (cumpleaños): $_dias'
                  : 'Días de anticipación (vencimiento): $_dias'),
              Slider(
                  value: _dias.toDouble(),
                  min: 0,
                  max: 14,
                  divisions: 14,
                  onChanged: (v) =>
                      setState(() => _dias = v.round())),
            ],
            if (_tipo == 'personalizado') ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fecha', style: AppTexto.cuerpo),
                subtitle: Text(fmtFecha(_fechaSel),
                    style: AppTexto.secundario),
                trailing: TextButton(
                  onPressed: () async {
                    final ini = DateTime.tryParse(_fechaSel) ??
                        ahoraHabana();
                    final f = await showDatePicker(
                      context: context,
                      initialDate: ini,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                    );
                    if (f != null && mounted) {
                      setState(() => _fechaSel =
                          '${f.year.toString().padLeft(4, '0')}-'
                          '${f.month.toString().padLeft(2, '0')}-'
                          '${f.day.toString().padLeft(2, '0')}');
                    }
                  },
                  child: const Text('Elegir'),
                ),
              ),
              const SizedBox(height: 8),
              // F4 (1.20): repetición del personalizado.
              SelectorIron<String>(
                valor: _frecuencia,
                tituloPanel: 'Repetición',
                opciones: const [
                  OpcionSelector('ninguna', 'Solo esa fecha'),
                  OpcionSelector('semanal', 'Cada semana (ese día)'),
                  OpcionSelector('mensual', 'Cada mes (ese día)'),
                ],
                alCambiar: (v) =>
                    setState(() => _frecuencia = v ?? 'ninguna'),
              ),
            ],
            // P-GES-66: el error del guardado, dentro del
            // formulario (que no se cerró).
            if (_errorGuardado != null) ...[
              const SizedBox(height: 8),
              Text(_errorGuardado!,
                  style: TextStyle(
                      color: AppColores.errorTexto(context))),
            ],
          ],
        ),
      acciones: [
        TextButton(
            // P-GES-66: durante el guardado no se sale.
            onPressed:
                _guardando ? null : () => Navigator.pop(context),
            child: const Text('Cancelar')),
        TextButton(
            // 1.36 H-C2 (136-978): sin título no se crea
            // (antes el diálogo cerraba sin feedback y
            // el recordatorio nacía sin título o se
            // perdía el gesto).
            onPressed: (_tituloCtrl.text.trim().isEmpty || _guardando)
                ? null
                : _crear,
            child: Text(_guardando ? 'Guardando…' : 'Crear')),
      ],
    );
  }
}
