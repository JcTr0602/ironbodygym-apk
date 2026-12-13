/// Pantallas F del Panel (1.11.0): F1, F3, F4, F5.
///
/// - F1: auditoría por persona con filtros (la de 1.8.0, sin
///   reescribirla). El dueño la ve completa; el entrenador, por
///   defecto, NO la ve (esta pantalla se lo dice; si Jc lo autoriza,
///   solo vería la suya).
/// - F3: errores de sync con los textos de Diagnóstico (sin segunda
///   redacción). SIN acción «Descartar» para ops de datos: solo
///   reintentar, o avisar al dueño. El descarte directo sin
///   reconciliar solo existe para fotos huérfanas (regla G5).
/// - F4: estado de sync del dueño: contadores y fechas, NUNCA
///   contenidos de ops. El dato «teléfonos con sync vieja» sale del
///   espejo real `sync_ultimo_sync` (CONTRATO_F4_20261024, 1.13.0):
///   una fila por usuario con su última sync efectiva (solo ops
///   APLICADAS); sin fila, «Sin registro de sync».
/// - F5: lista CERRADA de herramientas (reintentar cola, re-descargar
///   espejo, descartar huérfanas, tamaño de BD). PROHIBIDO: borrar
///   datos a mano, VACUUM, podar applied_ops, tocar watermarks o
///   secuencias. Cada herramienta pide confirmación y queda en la
///   auditoría local.
library;

import 'dart:convert';
import 'auditoria.dart' show clienteIdDePayload, payloadDeOp;

import 'package:flutter/material.dart';

import '../app_log.dart';
import '../auth.dart';
import '../negocio.dart' show clientePorId, fmtFecha, tiempoRelativo;
import '../tiempo.dart' show aHabana, ahoraHabana;
import '../bloque2_resto.dart';
import '../errores_sync.dart';
import '../localdb.dart';
import '../sync.dart';
import '../tipos_operacion.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';
import 'plantilla_sistema.dart';

Widget _soloDueno(String titulo) => Scaffold(
      // Sin appBarIron: función top-level, no hay BuildContext.
      appBar: AppBar(title: Text(titulo)),
      // F2E-34: la guarda «solo el dueño» es la misma en
      // las tres pantallas del archivo, con su aire (antes
      // un Center pelado pegado a los bordes en unas y
      // EstadoVacio completo en otras).
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(AppEspacio.lg),
          child: Text('Solo el dueño ve esta pantalla.',
              textAlign: TextAlign.center,
              style: AppTexto.cuerpo),
        ),
      ),
    );

/// Guardia F5 (1.14, M6.26): re-descargar un espejo solo con la
/// cola limpia. Con ops pendientes, el espejo bajado pisaría
/// cobros sin subir. -1 (aún cargando) también bloquea, como
/// antes: el botón solo se habilitaba con exactamente 0.
bool puedeRedescargarEspejo(int pendientes) => pendientes == 0;

/// 1.50 (A10-21·n): la puerta SEGURA de la re-descarga —
/// además del 0 verificado, exige que la ÚLTIMA carga no
/// haya fallado. El resquicio de F2E-34: una recarga que
/// fallaba DESPUÉS de un 0 ya verificado dejaba el 0 viejo
/// en pie y el botón solo miraba el número, así que se
/// podía re-descargar con la cola sin comprobar.
bool puedeRedescargarEspejoSeguro(
        {required int pendientes, required bool errorCarga}) =>
    !errorCarga && puedeRedescargarEspejo(pendientes);

/// F3B-28: el veredicto de Errores en UNA frase (nivel 1
/// de la plantilla de sistema): cuántas operaciones y
/// cuántas fotos huérfanas esperan decisión. Con cero,
/// la frase es la de orden — y la pantalla pinta su
/// vacío de siempre en vez de esta línea. Puro.
({TipoAviso tipo, String texto}) veredictoErroresSync({
  required int ops,
  required int huerfanas,
}) {
  final total = ops + huerfanas;
  if (total == 0) {
    return (
      tipo: TipoAviso.exito,
      texto: 'Sin errores: la sincronización no tiene nada atascado.',
    );
  }
  final partes = <String>[
    if (ops > 0)
      '$ops ${ops == 1 ? 'operación con error' : 'operaciones con error'}',
    if (huerfanas > 0)
      '$huerfanas '
          '${huerfanas == 1 ? 'foto huérfana' : 'fotos huérfanas'}',
  ];
  return (
    tipo: TipoAviso.error,
    texto: 'Hay $total ${total == 1 ? 'cosa' : 'cosas'} por atender: '
        '${partes.join(' y ')}.',
  );
}

/// F3B-28: el veredicto de Mantenimiento en UNA frase
/// (nivel 1): el estado de la cola, sin afirmar nada
/// que la lectura no sepa (cargando y error se nombran
/// como lo que son). Puro.
({TipoAviso tipo, String texto}) veredictoMantenimiento({
  required int pendientes,
  required bool errorCarga,
}) {
  if (errorCarga) {
    return (
      tipo: TipoAviso.error,
      texto: 'No se pudo comprobar la cola de sincronización.',
    );
  }
  if (pendientes < 0) {
    return (tipo: TipoAviso.info, texto: 'Comprobando la cola…');
  }
  if (pendientes == 0) {
    return (
      tipo: TipoAviso.exito,
      texto: 'Todo subió: la cola de sincronización está vacía.',
    );
  }
  return (
    tipo: TipoAviso.aviso,
    texto: 'Hay $pendientes '
        '${pendientes == 1 ? 'operación pendiente' : 'operaciones pendientes'} '
        'de subir.',
  );
}

Future<bool> _confirmar(BuildContext context, String titulo, String texto,
    {bool peligro = false, String etiquetaAccion = 'Confirmar'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => DialogoApp(
      titulo: titulo,
      iconoTitulo: peligro ? Icons.warning_amber_rounded : null,
      contenido: Text(texto),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar')),
        TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: peligro
                ? TextButton.styleFrom(
                    foregroundColor: AppColores.errorTexto(ctx))
                : null,
            // F2E-34: el botón nombra la acción concreta
            // que confirma, no un «Confirmar» genérico.
            child: Text(etiquetaAccion)),
      ],
    ),
  );
  return ok == true;
}

// ---------------------------------------------------------------------------
// F1: la auditoría enlaza DIRECTO desde el módulo Control del
// Panel desde la 1.25 (T121/F5-23): la intermedia
// AuditoriaPanelScreen (dos enlaces) se eliminó.
// ---------------------------------------------------------------------------

class ErroresSyncPanelScreen extends StatefulWidget {
  const ErroresSyncPanelScreen({super.key});
  @override
  State<ErroresSyncPanelScreen> createState() =>
      _ErroresSyncPanelScreenState();
}

class _ErroresSyncPanelScreenState extends State<ErroresSyncPanelScreen> {
  bool _cargando = true;
  List<Map<String, dynamic>> _ops = [];
  List<Map<String, dynamic>> _huerfanas = [];
  // (1.36 H-A2 136-776) acciones en curso por clave (op/foto):
  // guarda síncrona antes del primer await contra el doble
  // toque en Reintentar/Descartar.
  final Set<String> _enCurso = {};
  // (136-802) triestado de carga con EstadoError y reintento.
  String? _errorCarga;
  // F3B-28: la frescura del veredicto (nivel 1).
  DateTime? _cargadoEn;

  Future<void> _reintentarOp(Map<String, dynamic> op) async {
    final clave = 'op:${op['op_uuid'] ?? op['id']}';
    if (_enCurso.contains(clave)) return;
    setState(() => _enCurso.add(clave));
    try {
      await SyncEngine.instance.push();
      await _cargar();
    } catch (e) {
      // A10-22·n: antes era try/finally sin catch — un fallo
      // de push() escapaba sin bitácora, sin aviso y sin
      // recargar la lista. Se registra y se avisa.
      AppLog.error('ui', 'reintentar_op_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo reintentar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _enCurso.remove(clave));
    }
  }

  Future<void> _descartarHuerfana(Map<String, dynamic> f) async {
    final clave = 'foto:${f['id']}';
    if (_enCurso.contains(clave)) return;
    setState(() => _enCurso.add(clave));
    try {
      if (!await _confirmar(
          context,
          'Descartar foto huérfana',
          'Solo se borra la fila de la cola. '
              'No toca al cliente ni a su foto.',
          // F2E-34: descartar es destructivo y su
          // confirmación lo señala, como la re-descarga.
          peligro: true,
          etiquetaAccion: 'Descartar')) {
        return;
      }
      // A10-22·n: tras el diálogo, la pantalla puede estar
      // desmontada; no se sigue sin comprobar mounted.
      if (!mounted) return;
      // A10-30·n (SOL, matizada a los casts localizados):
      // parseo seguro del id — una fila a medias (id en
      // texto o ausente) ya no revienta con el cast duro
      // `(f['id'] as num)`: se salta con aviso.
      final fotoId = (f['id'] as num?)?.toInt() ??
          int.tryParse('${f['id'] ?? ''}');
      if (fotoId == null) {
        if (mounted) {
          mostrarSnack(context,
              'No se pudo descartar: la fila no trae un id válido.',
              significado: SignificadoChip.error);
        }
        return;
      }
      await descartarFotoHuerfana(fotoId);
      await registrarAccionMantenimiento(
          'descartar_foto_huerfana', {'foto_cola_id': f['id']});
      await _cargar();
    } catch (e) {
      // A10-22·n: mismo hueco que en _reintentarOp — el
      // fallo escapaba sin bitácora ni aviso.
      AppLog.error('ui', 'descartar_huerfana_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo descartar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _enCurso.remove(clave));
    }
  }
  // 1.25 T121 (F5-22): nombres de los clientes afectados por
  // las ops con error, precargados en lote.
  Map<int, String> _nombresClientes = {};

  @override
  void initState() {
    super.initState();
    // 1.26 (auditoría de botones, BAJA): guarda de dueño
    // propia — la ruta vive tras el Panel, pero la
    // pantalla lista ops con error CON nombres de
    // clientes; defensa en profundidad como en Ajustes
    // del gym: un no-dueño ni carga ni ve la lista.
    if (AuthService().isOwner) {
      _cargar();
    } else {
      _cargando = false;
    }
  }

  Future<void> _cargar() async {
    try {
      final ops = await opsConError();
      // 1.50 (A2-21·C): el conjunto descartable completo
      // (error de op rechazada + pendientes sin op viva y
      // viejas), no solo el de ops rechazadas.
      final huerfanas = await fotosHuerfanasDescartables();
      // F5-22: resolver los nombres de los clientes afectados
      // (cliente_id del payload) para identificar cada op.
      final nombres = <int, String>{};
      final ids = <int>{};
      for (final op in ops) {
        final cid = _clienteIdDeOp(op);
        if (cid != null) ids.add(cid);
      }
      for (final id in ids) {
        final c = await clientePorId(id);
        final n = '${c?['nombre'] ?? ''}'.trim();
        if (n.isNotEmpty) nombres[id] = n;
      }
      if (mounted) {
        setState(() {
          _ops = ops;
          _huerfanas = huerfanas;
          _nombresClientes = nombres;
          _errorCarga = null;
          _cargadoEn = ahoraHabana();
          _cargando = false;
        });
      }
    } catch (e) {
      // (136-802) el fallo no se pinta como «sin errores» sano.
      if (mounted) {
        setState(() {
          _errorCarga = mensajeErrorAmable(e);
          _cargando = false;
        });
      }
    }
  }

  /// F5-22: cliente_id del payload de una op (si lo trae).
  /// A10-14·n: la extracción vive en el extractor común.
  int? _clienteIdDeOp(Map<String, dynamic> op) =>
      clienteIdDePayload(payloadDeOp(op));

  /// F5-22: línea de contexto de una op con error — fecha y
  /// antigüedad, cliente afectado y estado en lenguaje llano
  /// (antes la fila era solo tipo + error + «estado: error»
  /// crudo: con dos errores del mismo tipo no había forma de
  /// saber cuál era cuál ni cuánto llevaba atascado).
  /// A10-06·n: el contexto de cada op se calcula una vez
  /// por fila cargada (antes cada repintado re-parseaba la
  /// fecha y re-decodificaba el payload).
  final _contextoOpCache = Expando<String>('contextoOp');

  String _contextoOp(Map<String, dynamic> op) {
    final cache = _contextoOpCache[op];
    if (cache != null) return cache;
    final r = _contextoOpSinCache(op);
    _contextoOpCache[op] = r;
    return r;
  }

  String _contextoOpSinCache(Map<String, dynamic> op) {
    final partes = <String>[];
    final creada = '${op['creada_ts'] ?? ''}';
    final f = DateTime.tryParse(creada);
    if (f != null) {
      final h = aHabana(f);
      final hh = '${h.hour}'.padLeft(2, '0');
      final mm = '${h.minute}'.padLeft(2, '0');
      partes.add('${fmtFecha(h.toIso8601String())} $hh:$mm');
      final rel = tiempoRelativo(creada);
      if (rel.isNotEmpty) partes.add(rel);
    }
    final cid = _clienteIdDeOp(op);
    if (cid != null) {
      partes.add('Cliente: ${_nombresClientes[cid] ?? '#$cid'}');
    } else {
      // Inscripciones: el payload trae el nombre del cliente
      // nuevo (aún sin id en este teléfono).
      try {
        final p = jsonDecode('${op['payload'] ?? ''}');
        final n = p is Map ? "${p['nombre'] ?? ''}".trim() : '';
        if (n.isNotEmpty) partes.add('Cliente: $n');
      } catch (_) {}
    }
    partes.add(op['estado'] == 'rechazada'
        ? 'Rechazada por el servidor'
        : 'Error al subir');
    return partes.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final soyDueno = AuthService().isOwner;
    // 1.26 (BAJA): guarda propia de dueño (ver initState).
    if (!soyDueno) {
      return Scaffold(
          appBar: appBarIron( 'Errores de sincronización'),
          body: const Center(
              child: Text('Solo el dueño revisa los errores.')));
    }
    return Scaffold(
      appBar: appBarIron( 'Errores de sincronización'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando sistema…')
          : _errorCarga != null
              ? EstadoError(
                  titulo: 'No se pudieron cargar los errores de sync',
                  detalle: _errorCarga,
                  onReintentar: () {
                    setState(() {
                      _errorCarga = null;
                      _cargando = true;
                    });
                    _cargar();
                  },
                )
              : ListView(
                  padding: const EdgeInsets.all(AppEspacio.lg),
                  children: [
                    // F3B-28 (nivel 1): el veredicto en
                    // una frase con su frescura abre la
                    // pantalla; los hallazgos van debajo
                    // (las ops con error primero, las
                    // fotos huérfanas después). Sin
                    // hallazgos manda el vacío de siempre
                    // y el veredicto no se duplica.
                    if (_ops.isNotEmpty || _huerfanas.isNotEmpty) ...[
                      Builder(builder: (context) {
                        final v = veredictoErroresSync(
                            ops: _ops.length,
                            huerfanas: _huerfanas.length);
                        return AvisoEstado(tipo: v.tipo, texto: v.texto);
                      }),
                      if (_cargadoEn != null) ...[
                        const SizedBox(height: AppEspacio.xs),
                        Text(
                          'Revisado a las '
                          '${_cargadoEn!.hour.toString().padLeft(2, '0')}:'
                          '${_cargadoEn!.minute.toString().padLeft(2, '0')}.',
                          style: AppTexto.minuscula.copyWith(
                              color: AppColores.textoSecundario(context)),
                        ),
                      ],
                      const SizedBox(height: 12),
                    ],
                    const Text(
                      'En palabras claras, con los textos de Diagnóstico. '
                  'Las operaciones de datos NO tienen botón «Descartar»: '
                  'descartar una op dejaría el cambio vivo en este '
                  'teléfono pero nunca llegaría al servidor. Solo se '
                  'descartan fotos huérfanas de ops rechazadas.',
                  style: AppTexto.secundario,
                ),
                const SizedBox(height: 12),
                if (_ops.isEmpty && _huerfanas.isEmpty)
                  // F5-22: vacío con el componente compartido
                  // y acción de revisar de nuevo.
                  EstadoVacio(
                    icono: Icons.sync_rounded,
                    titulo: 'Sin errores pendientes',
                    subtitulo:
                        'La sincronización no tiene operaciones '
                        'atascadas en este teléfono.',
                    textoAccion: 'Revisar de nuevo',
                    onAccion: _cargar,
                  )
                else ...[
                  for (final op in _ops)
                    Tarjeta(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.sync_problem_rounded,
                            color: AppColores.error),
                        title: Text(describirTipoOp('${op['tipo']}'),
                            style: AppTexto.cuerpo),
                        subtitle: Text(
                            '${resumenErrorDiagnostico('${op['error'] ?? ''}')}'
                            '\n${_contextoOp(op)}',
                            style: AppTexto.secundario),
                        trailing: op['estado'] == 'error'
                            ? TextButton(
                                onPressed: _enCurso.contains(
                                        'op:${op['op_uuid'] ?? op['id']}')
                                    ? null
                                    : () => _reintentarOp(op),
                                child: const Text('Reintentar'))
                            : const Text(
                                // (1.36 H-B4 136-865) dirigido al
                                // dueño que la está viendo.
                                'Rechazada: revísala tú; no se reintenta sola',
                                style: AppTexto.secundario),
                      ),
                    ),
                  for (final f in _huerfanas)
                    Tarjeta(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.broken_image_rounded,
                            color: AppColores.alertaTexto(context)),
                        title: const Text(
                            'Foto huérfana de op rechazada',
                            style: AppTexto.cuerpo),
                        subtitle: const Text(
                            'Se puede descartar sin reconciliar (regla '
                            'G5): solo borra la fila de la cola.',
                            style: AppTexto.secundario),
                        trailing: soyDueno
                            ? TextButton(
                                onPressed: _enCurso
                                        .contains('foto:${f['id']}')
                                    ? null
                                    : () => _descartarHuerfana(f),
                                child: const Text('Descartar'))
                            : null,
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// F4
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// F5
// ---------------------------------------------------------------------------

const _kTablasEspejoF5 = [
  'clientes',
  'pagos',
  'pagos_diarios',
  'ventas_suplementos',
  'servicio_ventas',
  'suplementos',
];

/// F5-14: etiquetas humanas de las tablas del espejo — el
/// selector de re-descarga mostraba nombres de base de datos
/// (pagos_diarios, servicio_ventas…), lenguaje del equipo de
/// desarrollo, no del negocio. El VALOR sigue siendo el nombre
/// técnico (lo usa la meta forzar_redescarga_<tabla>).
const _etiquetasTablaF5 = {
  'clientes': 'Clientes',
  'pagos': 'Pagos',
  'pagos_diarios': 'Pagos diarios',
  'ventas_suplementos': 'Ventas de suplementos',
  'servicio_ventas': 'Dosis y servicios',
  'suplementos': 'Suplementos (catálogo)',
  // SL-9 (G09-9): las demás tablas que pinta la verificación
  // del espejo, para que ninguna salga con su nombre crudo.
  'reservas': 'Reservas',
  'gympedia_solicitudes': 'Solicitudes de GymPedia',
  'permisos_bandeja': 'Bandeja de permisos',
  'espejo_gympedia_borradores': 'Borradores de GymPedia',
  'avisos_entrenadores': 'Avisos a entrenadores',
};

String _etiquetaTablaF5(String t) => _etiquetasTablaF5[t] ?? t;

/// SL-9 (G09-9): el traductor de tablas de la casa, público
/// para las demás pantallas del Panel (la verificación del
/// espejo lo usa en vez de pintar el nombre crudo de la tabla).
String etiquetaTablaEspejo(String t) => _etiquetaTablaF5(t);

class MantenimientoScreen extends StatefulWidget {
  const MantenimientoScreen({super.key});
  @override
  State<MantenimientoScreen> createState() => _MantenimientoScreenState();
}

class _MantenimientoScreenState extends State<MantenimientoScreen> {
  int _pendientes = -1;
  // F2E-34: la lectura de la cola falló — se distingue
  // de «comprobando» y de «cero conocido»: la puerta de
  // la re-descarga no afirma nada sin saberlo.
  bool _errorCarga = false;
  int _tamano = -1;
  String _tabla = 'clientes';
  // (1.36 H-B4 136-866) acción en curso: deshabilita e indica.
  bool _enCurso = false;
  // F3B-28: la frescura del veredicto (nivel 1).
  DateTime? _cargadoEn;

  Future<void> _accion(Future<void> Function() cuerpo) async {
    if (_enCurso) return;
    setState(() => _enCurso = true);
    try {
      await cuerpo();
    } catch (e) {
      if (mounted) {
        mostrarSnack(context,
            'No se pudo completar: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _enCurso = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final p = await LocalDb.instance.countPendingOps();
      final t = await tamanoBdLocal();
      if (mounted) {
        setState(() {
          _pendientes = p;
          _tamano = t;
          _errorCarga = false;
          _cargadoEn = ahoraHabana();
        });
      }
    } catch (e) {
      // F2E-34: fuera el catch tragado que dejaba un
      // «Comprobando…» eterno: el fallo se pinta con su
      // reintento y la re-descarga sigue bloqueada.
      AppLog.error('ui', 'mantenimiento_carga_fallo', d: '$e');
      if (mounted) setState(() => _errorCarga = true);
    }
  }

  String get _tamanoTexto {
    if (_tamano < 0) return '—';
    if (_tamano < 1024 * 1024) return '${(_tamano / 1024).toStringAsFixed(0)} KB';
    return '${(_tamano / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return _soloDueno('Mantenimiento');
    }
    void irSnack(String m) =>
        mostrarSnack(context, m, significado: SignificadoChip.exito);
    // F3B-28: reintentar la cola es la siguiente acción
    // (nivel 2) cuando hay pendientes — un solo cuerpo
    // para el botón, venga de donde venga el toque.
    Future<void> reintentarCola() async {
      if (!await _confirmar(context, 'Reintentar cola',
          'Se intentará subir la cola pendiente ahora.')) {
        return;
      }
      await SyncEngine.instance.push();
      await registrarAccionMantenimiento('f5_reintentar_cola', {});
      await _cargar();
      if (mounted) irSnack('Cola reintentada');
    }

    return Scaffold(
      appBar: appBarIron( 'Mantenimiento'),
      body: ListView(
        padding: const EdgeInsets.all(AppEspacio.lg),
        children: [
          // F3B-28 (nivel 1): el veredicto en una frase
          // con su frescura abre la pantalla.
          Builder(builder: (context) {
            final v = veredictoMantenimiento(
                pendientes: _pendientes, errorCarga: _errorCarga);
            return AvisoEstado(tipo: v.tipo, texto: v.texto);
          }),
          if (_cargadoEn != null) ...[
            const SizedBox(height: AppEspacio.xs),
            Text(
              'Comprobado a las '
              '${_cargadoEn!.hour.toString().padLeft(2, '0')}:'
              '${_cargadoEn!.minute.toString().padLeft(2, '0')}.',
              style: AppTexto.minuscula
                  .copyWith(color: AppColores.textoSecundario(context)),
            ),
          ],
          const SizedBox(height: 12),
          // 1.25 T121 (F5-14): la política de prohibiciones
          // vive en el CÓDIGO (lista cerrada de herramientas),
          // no como párrafo para el dueño.
          const Text(
            'Herramientas seguras: cada una pide confirmación '
            'y queda registrada en la auditoría local.',
            style: AppTexto.secundario,
          ),
          const SizedBox(height: 12),
          // F3B-28 (nivel 2): con pendientes, la única
          // primaria es reintentar la cola; sin
          // pendientes no hay bloque.
          if (_pendientes > 0) ...[
            AccionSiguienteSistema(
              icono: Icons.sync_rounded,
              etiqueta: _enCurso ? 'Reintentando…' : 'Reintentar cola de sync',
              onAccion: _enCurso ? null : () => _accion(reintentarCola),
            ),
            const SizedBox(height: 12),
          ],
          Tarjeta(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text('Ops pendientes de subir',
                              style: AppTexto.secundario),
                          Text(
                            _pendientes < 0 ? '—' : '$_pendientes',
                            style: AppTexto.metrica.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ]),
                          ),
                        ],
                      ),
                    ),
                    ChipEstado.semantico(
                      // (1.36 H-B4 136-866) -1 = aún comprobando.
                      texto: _pendientes < 0
                          ? _errorCarga
                              ? 'Sin comprobar'
                              : 'Comprobando…'
                          : _pendientes == 0
                              ? 'Al día'
                              : 'Pendientes',
                      significado: _pendientes < 0
                          ? _errorCarga
                              ? SignificadoChip.error
                              : SignificadoChip.neutral
                          : _pendientes == 0
                              ? SignificadoChip.exito
                              : SignificadoChip.alerta,
                    ),
                  ],
                ),
                const Divider(),
                Row(
                  mainAxisAlignment:
                      MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Tamaño de la BD local',
                        style: AppTexto.secundario),
                    Text(_tamanoTexto,
                        style: AppTexto.cuerpo.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ])),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // F3B-28 (nivel 4): las herramientas quedan
          // plegadas al final — re-descargar el espejo y
          // la puerta a descartar huérfanas ya no
          // compiten con el veredicto ni con la siguiente
          // acción. (Reintentar la cola subió al nivel 2.)
          DetalleTecnicoSistema(
            hijos: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.download_rounded,
                      color: AppColores.textoSecundario(context)),
                  title: const Text('Re-descargar tabla espejo',
                      style: AppTexto.cuerpo),
                  subtitle: Text(
                      // F2E-34 (ALTA): sin lectura no se
                      // afirma «sin cola pendiente» — con
                      // _pendientes = -1 la puerta dice
                      // «comprobando» (o el fallo), y el
                      // botón ya nace deshabilitado.
                      _pendientes < 0
                          ? _errorCarga
                              ? 'No se pudo comprobar la cola. Reinténtalo antes de re-descargar.'
                              : 'Comprobando la cola antes de permitir la re-descarga…'
                          : _pendientes > 0
                              ? 'Bloqueada: hay $_pendientes ops pendientes de subir. Vacía la cola primero: re-descargar ahora pisaría los cobros sin subir.'
                              : _errorCarga
                                  // A10-21·n: 0 viejo + carga
                                  // en error ≠ «se puede».
                                  ? 'La última comprobación falló: la re-descarga queda bloqueada hasta reintentar.'
                                  : 'Sin cola pendiente: se puede re-descargar.',
                      style: AppTexto.secundario),
                ),
                SelectorIron<String>(
                  valor: _tabla,
                  tituloPanel: 'Tabla espejo',
                  opciones: [
                    for (final t in _kTablasEspejoF5)
                      OpcionSelector(t, _etiquetaTablaF5(t))
                  ],
                  // F2E-34: con la re-descarga bloqueada,
                  // el selector se presenta bloqueado (sin
                  // onChanged no acepta cambios), no activo
                  // bajo un subtítulo que dice lo contrario.
                  alCambiar: puedeRedescargarEspejoSeguro(
                          pendientes: _pendientes,
                          errorCarga: _errorCarga)
                      ? (v) => setState(() => _tabla = v ?? 'clientes')
                      : null,
                ),
                // A10-21·n: con la carga en error, el
                // Reintentar va DESTACADO y la única salida
                // alternativa es la forzada, separada y con
                // su propia confirmación explícita.
                if (_errorCarga) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _enCurso ? null : _cargar,
                      child: const Text('Reintentar'),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _enCurso
                          ? null
                          : () => _accion(() async {
                                if (!await _confirmar(context,
                                    'Re-descargar SIN comprobar la cola',
                                    'La última comprobación de la '
                                    'cola FALLÓ: no se sabe si hay '
                                    'operaciones pendientes de '
                                    'subir y re-descargar podría '
                                    'pisarlas. Esta es una salida '
                                    'forzada: confirma solo si '
                                    'aceptas ese riesgo.',
                                    peligro: true,
                                    etiquetaAccion:
                                        'Re-descargar de todos modos')) {
                                  return;
                                }
                                await LocalDb.instance.setMeta(
                                    'forzar_redescarga_$_tabla', '1');
                                await SyncEngine.instance.pull();
                                await registrarAccionMantenimiento(
                                    'f5_redescargar_espejo_forzada',
                                    {'tabla': _tabla});
                                await _cargar();
                                if (mounted) {
                                  irSnack(
                                      '${_etiquetaTablaF5(_tabla)}: tabla re-descargada (forzada)');
                                }
                              }),
                      child: const Text(
                          'Re-descargar de todos modos (forzado)'),
                    ),
                  ),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: (!_enCurso &&
                            puedeRedescargarEspejoSeguro(
                                pendientes: _pendientes,
                                errorCarga: _errorCarga))
                        ? () => _accion(() async {
                              if (!await _confirmar(context,
                                  'Re-descargar ${_etiquetaTablaF5(_tabla)}',
                                  'El espejo bajado del servidor reemplazará la tabla local «${_etiquetaTablaF5(_tabla)}». Sin cola pendiente, no hay cobros que perder.',
                                  peligro: true,
                                  etiquetaAccion: 'Re-descargar')) {
                                return;
                              }
                              await LocalDb.instance.setMeta(
                                  'forzar_redescarga_$_tabla', '1');
                              await SyncEngine.instance.pull();
                              await registrarAccionMantenimiento(
                                  'f5_redescargar_espejo',
                                  {'tabla': _tabla});
                              await _cargar();
                              if (mounted) {
                                irSnack(
                                    '${_etiquetaTablaF5(_tabla)}: tabla re-descargada');
                              }
                            })
                        : null,
                    child: const Text('Ejecutar'),
                  ),
                ),
              ],
            ),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.broken_image_rounded,
                  color: AppColores.naranja),
              title: const Text('Descartar fotos huérfanas',
                  style: AppTexto.cuerpo),
              subtitle: const Text(
                  'Solo huérfanas de operaciones rechazadas. Ábrelos '
                  'en Errores de sincronización para descartarlas '
                  'una a una.',
                  style: AppTexto.secundario),
              trailing: TextButton(
                onPressed: () => Navigator.push(
                    context,
                    RutaIron(
                        builder: (_) => const ErroresSyncPanelScreen())),
                child: const Text('Abrir errores'),
              ),
            ),
            ],
          ),
        ],
      ),
    );
  }
}
