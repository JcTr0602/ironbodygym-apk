import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../acceso_bloqueo.dart';
import '../app_log.dart';
import '../auth.dart';
import '../invitados.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../sis_admin.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

/// 1.21 — Panel del candado de acceso (solo dueño).
///
/// Pone y quita pausas de acceso: global, por app, por rol o
/// por persona. Cada cambio viaja como op `acceso_bloqueo_set`
/// (SOLO_ADMIN en el servidor) y el estado baja a todos los
/// teléfonos por el espejo `acceso_bloqueos`. Quitar un candado
/// es una baja lógica (activo=0): el historial queda en el
/// servidor. La sesión de nadie se cierra: al reactivar, cada
/// quien continúa donde estaba y sus ops retenidas salen solas.
/// 1.39 (corr139-g6 nº40 · G6-02): ¿la fila del candado está
/// VIGENTE a la hora estimada del servidor? Una fila con
/// `expira_ts` ya pasado NO cuenta como activa aunque el
/// espejo la siga trayendo con activo=1 (la baja llega con
/// la sync, tarde): es la misma regla de caducidad que
/// `evaluarBloqueoLocal` aplica en el teléfono pausado.
/// Sin caducidad legible, la fila cuenta vigente. Pura.
/// A10-18·h: ids de candado con una op `acceso_bloqueo_set`
/// TODAVÍA en la cola (pendiente/error). [alta] true recoge
/// las altas (activo != 0) y false las bajas (activo == 0).
/// El reflejo local del panel se reconcilia contra esto
/// además del espejo: una op rechazada o cancelada en la
/// Cola ya no deja un candado fantasma «llegando» ni sigue
/// ocultando un candado que sigue activo. Pura.
Set<String> idsCandadoEnVuelo(List<Map<String, dynamic>> ops,
    {required bool alta}) {
  final ids = <String>{};
  for (final op in ops) {
    if ('${op['tipo'] ?? ''}' != 'acceso_bloqueo_set') continue;
    try {
      final crudo = op['payload'];
      final p = crudo is String
          ? jsonDecode(crudo)
          : crudo is Map
              ? crudo
              : null;
      if (p is! Map) continue;
      final esAlta = p['activo'] != 0 && p['activo'] != false;
      if (esAlta == alta) {
        final id = '${p['id'] ?? ''}';
        if (id.isNotEmpty) ids.add(id);
      }
    } catch (_) {
      // Payload ilegible: no aporta evidencia; se ignora.
    }
  }
  return ids;
}

bool candadoFilaVigente(
    Map<String, dynamic> f, DateTime ahoraServidor) {
  final expira = DateTime.tryParse('${f['expira_ts'] ?? ''}');
  if (expira == null) return true;
  return ahoraServidor.isBefore(expira);
}

/// 1.39 (corr139-g6b · G6-03 pata 1): rótulo FIEL de una fila
/// de candado. Con alcance «app» el valor guardado puede ser
/// «ambas» (el selector queda libre en ese alcance y
/// `appForzadaCandado` no lo ata): antes, todo valor distinto
/// de «gestion» se rotulaba «App: Clientes» y un candado de
/// ambas apps se presentaba como si fuera solo de Clientes.
/// Pura: [nombresPersonas] resuelve el nombre de «persona».
String tituloFilaCandado(Map<String, dynamic> f,
    Map<String, String> nombresPersonas) {
  final objetivo = f['objetivo']?.toString();
  switch ('${f['alcance'] ?? ''}') {
    case 'global':
      return 'Todos · ambas apps';
    case 'app':
      return switch (f['app']) {
        'gestion' => 'App: Gestión',
        'ambas' => 'App: ambas',
        _ => 'App: Clientes',
      };
    case 'rol':
      return 'Rol: ${objetivo ?? ''}';
    case 'persona':
      final nombre = objetivo == null
          ? null
          : (nombresPersonas[objetivo] ?? objetivo);
      return 'Persona: $nombre';
    default:
      return '${f['alcance'] ?? ''}';
  }
}

/// 1.39 (corr139-g6b · G6-03 patas 2 y 3): texto del objetivo
/// en la confirmación de «Aplicar candado». El switch gana el
/// caso «app» (antes caía al default de persona con
/// objetivo == null y la confirmación decía «la persona
/// null») y el default solo nombra a la persona ELEGIDA
/// cuando el alcance es «persona»: fuera de ese alcance un
/// resto de selección anterior jamás se anuncia como
/// objetivo. Pura.
String objetivoTxtCandado({
  required String alcance,
  required String rol,
  required String appEfectiva,
  required String? personaNombre,
  required String? objetivo,
}) {
  return switch (alcance) {
    'global' => 'todas las cuentas',
    'rol' => switch (rol) {
        'entrenador' => 'los entrenadores',
        'cliente' => 'los clientes',
        'invitado' => 'los invitados',
        _ => 'el rol $rol',
      },
    'app' => switch (appEfectiva) {
        'gestion' => 'la app Gestión',
        'clientes' => 'la app Clientes',
        _ => 'ambas apps',
      },
    _ => personaNombre ?? 'la persona $objetivo',
  };
}

class PanelCandadoScreen extends StatefulWidget {
  const PanelCandadoScreen({super.key});

  @override
  State<PanelCandadoScreen> createState() => _PanelCandadoScreenState();
}

class _PanelCandadoScreenState extends State<PanelCandadoScreen> {
  final _db = LocalDb.instance;
  bool _cargando = true;
  bool _guardando = false;
  // Yunque R5-M2-5: un fallo de la lectura del espejo no
  // puede pintarse como «Ningún candado activo».
  bool _falloCarga = false;

  /// 1.28 (M5-A7/R2M5-H07): candados en curso de retirada,
  /// por id: un doble toque sobre la misma fila no abre
  /// dos diálogos ni encola dos bajas.
  final Set<String> _quitandoIds = {};
  List<Map<String, dynamic>> _activos = [];

  /// 1.36 H-C1 (136-454): reflejo LOCAL de las ops de
  /// candado recién encoladas que el espejo aún no trae:
  /// al aplicar, la fila nace aquí marcada «Por
  /// sincronizar» en vez de que la lista «siga igual»
  /// hasta que la op aterrice; al quitar, el id queda
  /// oculto hasta que el espejo confirme la baja.
  final List<Map<String, dynamic>> _aplicadosPendientes = [];
  final Set<String> _retiradosPendientes = {};
  List<({String tid, String nombre})> _entrenadores = [];
  final Map<String, String> _nombresPersonas = {};

  String _alcance = 'global';
  String _app = 'ambas';
  String _rol = 'entrenador';
  String _personaTipo = 'entrenador';
  String? _personaTid;
  // Campo 2026-11-03 (Jc): la persona de Clientes se ELIGE en un
  // buscador por nombre; teclear el id de la ficha queda solo
  // como vía manual de respaldo (p. ej. sin conexión, cuando la
  // lista de invitados no puede bajar).
  PersonaCandado? _personaElegida;
  bool _idManual = false;
  final _idManualCtrl = TextEditingController();
  final _mensajeCtrl = TextEditingController();
  int _horasCaducidad = 0;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _idManualCtrl.dispose();
    _mensajeCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    if (mounted) setState(() => _cargando = true);
    try {
      final filas = await _db.allMirror('acceso_bloqueos');
      // 1.39 (nº40 · G6-02): la foto del panel solo cuenta
      // candados VIGENTES: la fila caducada para la hora
      // estimada del servidor sale de la lista y del conteo
      // de la tarjeta de estado, igual que ya no pausa a
      // nadie en su teléfono.
      final ahoraSrv =
          AccesoBloqueoService.instance.ahoraServidorEstimada();
      final activos = filas
          .where((f) =>
              (f['activo'] == 1 || f['activo'] == true) &&
              candadoFilaVigente(f, ahoraSrv))
          .toList()
        ..sort((a, b) => '${b['creada_ts'] ?? ''}'
            .compareTo('${a['creada_ts'] ?? ''}'));
      // Nombres de entrenadores (meta usuarios_apk, sin el dueño).
      final entrenadores = <({String tid, String nombre})>[];
      _nombresPersonas.clear();
      try {
        final raw = await _db.getMeta('usuarios_apk');
        if (raw != null && raw.isNotEmpty) {
          for (final u in jsonDecode(raw) as List) {
            final m = Map<String, dynamic>.from(u as Map);
            final tid = '${m['telegram_id'] ?? ''}';
            // Argón Acceso #11: el dueño se excluye por SU
            // telegram id de sesión, no por un id escrito a mano.
            if (tid.isEmpty ||
                tid == '${AuthService().telegramId}') {
              continue;
            }
            final nombre = '${m['nombre'] ?? m['username'] ?? tid}';
            entrenadores.add((tid: tid, nombre: nombre));
            _nombresPersonas[tid] = nombre;
          }
        }
      } catch (_) {}
      // 1.36 H-C1 (136-454): poda del reflejo local — lo
      // que el espejo ya trae deja de ser «pendiente», y
      // una baja ya confirmada deja de ocultarse.
      // A10-18·h: la poda también se reconcilia contra las
      // ops VIVAS de la cola: si la op de alta ya no está
      // (rechazada/cancelada) y el espejo no la trae, el
      // reflejo «llegando» se cae; si la op de baja ya no
      // está y el espejo sigue trayendo la fila, deja de
      // ocultarse (el candado sigue activo de verdad).
      final idsEspejo = {for (final f in activos) '${f['id']}'};
      Set<String>? enVueloAlta;
      Set<String>? enVueloBaja;
      try {
        final ops = await _db
            .pendingOps(tipos: const ['acceso_bloqueo_set']);
        enVueloAlta = idsCandadoEnVuelo(ops, alta: true);
        enVueloBaja = idsCandadoEnVuelo(ops, alta: false);
      } catch (_) {
        // Sin lectura de cola: solo la poda clásica.
      }
      _aplicadosPendientes.removeWhere((f) =>
          idsEspejo.contains('${f['id']}') ||
          (enVueloAlta != null && !enVueloAlta.contains('${f['id']}')));
      _retiradosPendientes.removeWhere((id) =>
          !idsEspejo.contains(id) ||
          (enVueloBaja != null && !enVueloBaja.contains(id)));
      final visibles = activos
          .where((f) => !_retiradosPendientes.contains('${f['id']}'))
          .toList();
      // 1.39 (nº40): el reflejo local pendiente pasa por el
      // mismo filtro de vigencia que el espejo.
      final compuestos = [
        ..._aplicadosPendientes
            .where((f) => candadoFilaVigente(f, ahoraSrv)),
        ...visibles,
      ];
      // 1.49 (A10-04·h): los nombres de clientes se resuelven
      // SOLO para los objetivos «persona» que la lista va a
      // pintar (antes: espejo de clientes ENTERO en cada
      // carga para un puñado de ids). Mismo orden de
      // resolución que antes — entrenadores primero (arriba)
      // y el cliente pisa si su id coincide — y mismo
      // fallback si el id no está en el espejo: el título
      // cae al id crudo, como con el mapa sin esa entrada.
      try {
        final idsClientes = <int>{
          for (final f in compuestos)
            if ('${f['alcance'] ?? ''}' == 'persona')
              if (int.tryParse('${f['objetivo'] ?? ''}') != null)
                int.tryParse('${f['objetivo'] ?? ''}')!,
        };
        if (idsClientes.isNotEmpty) {
          for (final c
              in await _db.mirrorPorIds('clientes', idsClientes.toList())) {
            final id = '${c['id'] ?? ''}';
            if (id.isNotEmpty) {
              _nombresPersonas[id] = '${c['nombre'] ?? id}';
            }
          }
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _activos = compuestos;
        _entrenadores = entrenadores;
        _cargando = false;
        _falloCarga = false;
      });
      // Fase 2 (sin bloquear la pintura): nombres de invitados
      // para que un candado por invitado se lea con su nombre y
      // no con el id crudo en la lista de activos.
      unawaited(_cargarNombresInvitados());
    } catch (e) {
      // Yunque R5-M2-5: el fallo queda en bitácora y se
      // pinta como error, no como «sin candados».
      AppLog.error('ui', 'carga_fallo', d: 'panel_candado: $e');
      if (mounted) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  Future<void> _cargarNombresInvitados() async {
    // 1.49 (A10-04·h): solo se resuelven los objetivos
    // «persona» de los candados pintados que aún no tienen
    // nombre (antes: hasta 500 invitados por RPC para un
    // puñado de ids). Cada id va por su detalle; si falla
    // (sin conexión), ese candado se queda con el id en la
    // lista, como antes cuando la lista entera fallaba.
    try {
      final porResolver = <String>{
        for (final f in _activos)
          if ('${f['alcance'] ?? ''}' == 'persona')
            if ('${f['objetivo'] ?? ''}'.isNotEmpty &&
                !_nombresPersonas.containsKey('${f['objetivo'] ?? ''}'))
              '${f['objetivo'] ?? ''}',
      };
      if (porResolver.isEmpty) return;
      var cambio = false;
      for (final id in porResolver) {
        try {
          final det = await InvitadosService().detalle(id);
          if (det.id == id && _nombresPersonas[id] != det.nombre) {
            _nombresPersonas[id] = det.nombre;
            cambio = true;
          }
        } catch (_) {
          // Ese invitado no se pudo resolver: su candado
          // sigue con el id; los demás continúan.
        }
      }
      if (cambio && mounted) setState(() {});
    } catch (_) {
      // El resto del panel no se entera.
    }
  }

  String _tituloFila(Map<String, dynamic> f) =>
      tituloFilaCandado(f, _nombresPersonas);

  /// 1.36 CAMPO C-1: la caducidad de una fila como pieza
  /// propia de su tarjeta (antes iba fundida en una línea
  /// de detalle con el mensaje). Misma lectura de
  /// `expira_ts` y misma conversión a hora de La Habana.
  String _caducidadFila(Map<String, dynamic> f) {
    final expira = DateTime.tryParse('${f['expira_ts'] ?? ''}');
    if (expira == null) return 'Sin caducidad';
    final h = aHabana(expira);
    return 'Caduca el ${h.day.toString().padLeft(2, '0')}/'
        '${h.month.toString().padLeft(2, '0')} · '
        '${h.hour.toString().padLeft(2, '0')}:'
        '${h.minute.toString().padLeft(2, '0')}';
  }

  /// 1.36 CAMPO C-1: la tarjeta de estado que abre la
  /// pantalla — el estado manda: si hay candado (y de
  /// quién) o si todo está abierto, antes que el
  /// formulario. Solo composición sobre el `_activos`
  /// de siempre; la mecánica no se toca.
  Widget _tarjetaEstado(BuildContext context) {
    final pausado = _activos.isNotEmpty;
    // F2E-29: si TODO lo activo aún viaja (encolado, sin
    // confirmar por el espejo), la tarjeta no dice
    // «Pausado» a secas: dice que está en camino, con las
    // mismas palabras que la fila y el aviso.
    final enCamino = pausado &&
        _activos.every((f) => f['_pendienteSync'] == true);
    final algunoEnCamino =
        _activos.any((f) => f['_pendienteSync'] == true);
    return Tarjeta(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (pausado)
            IconoModuloBadge.naranja(Icons.lock_rounded)
          else
            IconoModuloBadge.verde(Icons.lock_open_rounded),
          const SizedBox(width: AppEspacio.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pausado
                      ? enCamino
                          ? 'Candado en camino'
                          : 'Acceso pausado'
                      : 'Acceso abierto',
                  style: AppTexto.titulo,
                ),
                const SizedBox(height: AppEspacio.xs),
                Text(
                  pausado
                      ? _activos.length == 1
                          ? 'Hay 1 candado activo: '
                              '${_tituloFila(_activos.first)}.'
                          : 'Hay ${_activos.length} candados '
                              'activos ahora mismo.'
                      : 'Ningún candado activo: todas las apps '
                          'están abiertas ahora mismo.',
                  style: AppTexto.secundario.copyWith(
                      color: AppColores.textoSecundario(context)),
                ),
                // F2E-29: la verdad temporal también en el
                // detalle de la tarjeta, con las mismas
                // palabras que la fila y el aviso.
                if (pausado && algunoEnCamino) ...[
                  const SizedBox(height: AppEspacio.xs),
                  Text(
                    'Aplicado en este teléfono · llegando a '
                    'los demás al sincronizar.',
                    style: AppTexto.secundario.copyWith(
                        color:
                            AppColores.textoSecundario(context)),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppEspacio.sm),
          ChipEstado.semantico(
            texto: pausado
                ? enCamino
                    ? 'Por sincronizar'
                    : 'Pausado'
                : 'Abierto',
            significado: pausado
                ? enCamino
                    ? SignificadoChip.info
                    : SignificadoChip.alerta
                : SignificadoChip.exito,
          ),
        ],
      ),
    );
  }

  /// 1.36 CAMPO C-1: cada candado activo como tarjeta
  /// propia — alcance como título, su mensaje, su
  /// caducidad y el levantar a un toque (el mismo
  /// `_quitar` de siempre, con su confirmación).
  Widget _tarjetaCandadoActivo(
      BuildContext context, Map<String, dynamic> f) {
    final mensaje = '${f['mensaje'] ?? ''}'.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconoModuloBadge.naranja(Icons.lock_rounded),
                const SizedBox(width: AppEspacio.md),
                Expanded(
                  child: Text(_tituloFila(f),
                      style: AppTexto.subtitulo),
                ),
                // 1.36 H-C1 (136-454): la fila encolada y
                // aún no sincronizada se rotula como tal.
                if (f['_pendienteSync'] == true)
                  const ChipEstado.semantico(
                    // F2E-29: la fila dice su verdad
                    // temporal — aplicado AQUÍ, llegando
                    // a los demás; no un «Activo» a secas.
                    texto: 'Llegando a los demás',
                    significado: SignificadoChip.info,
                  )
                else
                  const ChipEstado.semantico(
                    texto: 'Activo',
                    significado: SignificadoChip.alerta,
                  ),
              ],
            ),
            if (mensaje.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              Text('«$mensaje»', style: AppTexto.cuerpo),
            ],
            const SizedBox(height: AppEspacio.sm),
            Row(
              children: [
                Icon(Icons.schedule_rounded,
                    size: 16,
                    color: AppColores.textoSecundario(context)),
                const SizedBox(width: AppEspacio.xs),
                Expanded(
                  child: Text(_caducidadFila(f),
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(
                              context))),
                ),
                // BotonSecundario es de ancho completo:
                // en la fila va acotado. F2E-30: sin ancho
                // fijo de 128 dp — la cota crece con la
                // escala de letra del sistema.
                ConstrainedBox(
                  constraints: const BoxConstraints(
                      minWidth: 128, maxWidth: 220),
                  child: BotonSecundario(
                    texto: 'Quitar',
                    icono: Icons.lock_open_rounded,
                    onPressed: () => _quitar(f),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// P-GES-85: el envío devuelve resultado EXPLÍCITO
  /// (encolada/descartada/error): el llamador anuncia el
  /// estado «encolado» con su palabra honesta y, si la cola
  /// falló, NO pinta la fila como aplicada.
  Future<ResultadoCandado> _enviarOp(
      Map<String, dynamic> payload) async {
    // 1.28 (M5-A7/R1M5-8): guarda de dueño en el MÉTODO
    // (defensa en profundidad, patrón P-1 de la casa): el
    // build esconde la pantalla, pero ningún camino
    // encola un candado sin ser el dueño (el servidor
    // además lo exige: la op es SOLO_ADMIN).
    if (!AuthService().isOwner) return ResultadoCandado.descartada;
    try {
      await _db.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'acceso_bloqueo_set',
        payload: payload,
      );
    } catch (e) {
      AppLog.error('ui', 'candado_encolar_fallo', d: '$e');
      return ResultadoCandado.error;
    }
    // 1.23 (auditoría extra P3): sin await — no congelar la UI.
    // Delta panel M2: helper compartido (consume el error
    // asíncrono; el try/catch de antes no lo veía).
    SyncEngine.instance.pushEnSegundoPlano();
    return ResultadoCandado.encolada;
  }

  Future<void> _crear() async {
    // 1.28 (M5-A7/R1M5-8 + R2M5-H07): guarda de dueño en
    // el método y candado anti-doble-toque tomado AL
    // ENTRAR (check-and-set síncrono): antes _guardando
    // se activaba tras la validación y el diálogo de
    // confirmación, y dos toques rápidos abrían dos
    // diálogos y encolaban dos candados. El finally lo
    // libera en TODAS las salidas de _crearReal.
    if (!AuthService().isOwner) return;
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      await _crearReal();
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _crearReal() async {
    String? objetivo;
    if (_alcance == 'rol') {
      objetivo = _rol;
    } else if (_alcance == 'persona') {
      objetivo = _personaTipo == 'entrenador'
          ? _personaTid
          : (_idManual
              ? _idManualCtrl.text.trim()
              : _personaElegida?.id);
      if (objetivo == null || objetivo.isEmpty) {
        // F2E-30: la validación nombra el control que
        // falta, no solo «la persona».
        mostrarSnack(
            context,
            _personaTipo == 'entrenador'
                ? 'Falta elegir el entrenador en el selector '
                    '«Entrenador».'
                : _idManual
                    ? 'Falta escribir el id en el campo '
                        '«Id del cliente o invitado».'
                    : 'Falta elegir la persona en el campo '
                        '«Cliente o invitado» (toca para buscar).',
            significado: SignificadoChip.alerta);
        return;
      }
      // El id tecleado a mano debe ser de un cliente o
      // invitado conocido: un dígito mal puesto no debe pausar
      // a un desconocido ni quedarse en silencio sin pausar a
      // nadie. (El antiguo rechazo por colisión con telegram_id
      // de entrenadores se retiró en la 1.23: con tipo_objetivo
      // explícito en la op, cada evaluador casa solo dentro de
      // su dominio y la colisión numérica es inocua — veredicto
      // de Argón, condición B del diseño.)
      if (_personaTipo != 'entrenador') {
        if (_idManual) {
          final conocida = await _esPersonaConocida(objetivo);
          if (!mounted) return;
          if (!conocida) {
            mostrarSnack(
                context,
                'Ese id no es de ningún cliente ni invitado '
                'conocido. Revisa el número o usa el buscador.',
                significado: SignificadoChip.alerta);
            return;
          }
        }
      }
    }
    // P-GES-85: guarda contra candado DUPLICADO — ya hay uno
    // vigente (espejo) o encolado (reflejo local) para la
    // misma identidad de dominio: no se crea otro. Las filas
    // reales guardan la identidad en «objetivo»; el contrato
    // la lee como «identidad» (adaptador en el punto de uso).
    if (_alcance == 'persona' && objetivo != null) {
      final existentes = <Map<String, dynamic>>[
        for (final f in _activos)
          {
            'identidad': '${f['objetivo'] ?? ''}',
            'vigente': true,
            'encolado': false,
          },
        for (final f in _aplicadosPendientes)
          {
            'identidad': '${f['objetivo'] ?? ''}',
            'vigente': false,
            'encolado': true,
          },
      ];
      if (candadoDuplicado(
          identidadDominio: objetivo,
          candadosExistentes: existentes)) {
        mostrarSnack(context,
            'Ya hay un candado vigente o encolado para esa '
            'persona. Quítalo antes de crear otro.',
            significado: SignificadoChip.alerta);
        return;
      }
    }
    // 1.36 H-B1 (136-455): la confirmación RESUME lo que se
    // va a aplicar — objetivo, app, caducidad y mensaje —
    // no una frase genérica sobre «el alcance elegido».
    final appEfectiva = _alcance == 'global'
        ? 'ambas'
        : (appForzadaCandado(
                alcance: _alcance,
                rol: _rol,
                personaTipo: _personaTipo) ??
            _app);
    // 1.39 (corr139-g6b · G6-03): caso «app» y persona solo
    // dentro de su alcance — ver objetivoTxtCandado.
    final objetivoTxt = objetivoTxtCandado(
      alcance: _alcance,
      rol: _rol,
      appEfectiva: appEfectiva,
      personaNombre:
          _alcance == 'persona' ? _personaElegida?.nombre : null,
      objetivo: objetivo,
    );
    final caducidadTxt = _horasCaducidad > 0
        ? 'Caduca en $_horasCaducidad h.'
        : 'Sin caducidad: dura hasta que lo quites.';
    final mensajePrevio = _mensajeCtrl.text.trim();
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Aplicar candado',
      mensaje: 'Objetivo: $objetivoTxt.\n'
          'App: ${switch (appEfectiva) {
            'gestion' => 'Gestión',
            'clientes' => 'Clientes',
            _ => 'ambas apps',
          }}.\n'
          '$caducidadTxt\n'
          '${mensajePrevio.isNotEmpty ? 'Mensaje: «$mensajePrevio».\n' : 'Sin mensaje para el usuario.\n'}'
          '\nSe pausará el acceso según ese resumen. '
          'Nadie pierde su sesión ni su trabajo pendiente: al '
          'quitar el candado, todo continúa.',
      aceptar: 'Aplicar',
      icono: Icons.lock_rounded,
    );
    if (!ok || !mounted) return;
    final mensaje = _mensajeCtrl.text.trim();
      // 1.23 (tipo_objetivo): el dominio de la persona viaja
      // explícito en la op; cada evaluador casará solo dentro
      // de su dominio.
      final tipoObj = _alcance == 'persona' && objetivo != null
          ? tipoObjetivoCandado(
              personaTipo: _personaTipo,
              esInvitado: _personaElegida?.esInvitado ?? false,
              idManual: _idManual,
              objetivo: objetivo)
          : null;
      final idNuevo = const Uuid().v4();
      final opNueva = <String, dynamic>{
        'id': idNuevo,
        'alcance': _alcance,
        // C-1: la app sale DERIVADA del objetivo (regla D), no
        // del selector libre: una combinación incoherente la
        // rechazaba el servidor en silencio tras el «Candado
        // aplicado». Sin derivación posible (alcance «app»),
        // manda el selector.
        // A10-10·h: la MISMA appEfectiva que resumió la
        // confirmación — antes se derivaba otra vez aquí y
        // una divergencia haría diferir lo enviado de lo
        // confirmado.
        'app': appEfectiva,
        if (objetivo != null) 'objetivo': objetivo,
        if (tipoObj != null) 'tipo_objetivo': tipoObj,
        if (mensaje.isNotEmpty) 'mensaje': mensaje,
        'activo': 1,
        if (_horasCaducidad > 0)
          'expira_ts': isoHabana(
              ahoraHabana().add(Duration(hours: _horasCaducidad))),
      };
      final resultado = await _enviarOp(opNueva);
      if (!mounted) return;
      // P-GES-85: si la cola falló, no hay fila ni éxito.
      if (resultado != ResultadoCandado.encolada) {
        mostrarSnack(context, palabraCandado(resultado),
            significado: SignificadoChip.error);
        return;
      }
      // 1.36 H-C1 (136-454): la op encolada se refleja al
      // instante como fila «Por sincronizar».
      _aplicadosPendientes.add({
        ...opNueva,
        '_pendienteSync': true,
        'creada_ts': isoHabana(ahoraHabana()),
      });
      if (!mounted) return;
      _mensajeCtrl.clear();
      // P-GES-85: el estado encolado se dice honesto.
      mostrarSnack(context,
          '${palabraCandado(ResultadoCandado.encolada)}. '
          'Llegará a cada teléfono cuando sincronice.');
      await _cargar();
  }

  Future<void> _quitar(Map<String, dynamic> f) async {
    // 1.28 (M5-A7/R1M5-8 + R2M5-H07): guarda de dueño en
    // el método y anti-doble-toque por fila tomado ANTES
    // del diálogo (check-and-set síncrono).
    if (!AuthService().isOwner) return;
    final idFila = '${f['id']}';
    if (!_quitandoIds.add(idFila)) return;
    try {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Quitar candado',
        mensaje: 'Se reactivará el acceso de «${_tituloFila(f)}» '
            'en cuanto cada teléfono sincronice. Las operaciones '
            'retenidas saldrán solas.',
        aceptar: 'Quitar',
        icono: Icons.lock_open_rounded,
      );
      if (!ok) return;
      final resultado = await _enviarOp({
        'id': idFila,
        'alcance': '${f['alcance'] ?? 'global'}',
        'app': '${f['app'] ?? 'ambas'}',
        if (f['objetivo'] != null) 'objetivo': '${f['objetivo']}',
        // El tipo viaja si la fila lo trae (si no, el servidor
        // preserva el guardado al desactivar: condición A).
        if (f['tipo_objetivo'] != null)
          'tipo_objetivo': '${f['tipo_objetivo']}',
        if ((f['mensaje']?.toString() ?? '').isNotEmpty)
          'mensaje': '${f['mensaje']}',
        'activo': 0,
      });
      // P-GES-85: baja no encolada = la fila NO se oculta.
      if (resultado != ResultadoCandado.encolada) {
        if (mounted) {
          mostrarSnack(context, palabraCandado(resultado),
              significado: SignificadoChip.error);
        }
        return;
      }
      // 1.36 H-C1 (136-454): la baja encolada oculta la
      // fila al instante hasta que el espejo la confirme.
      _retiradosPendientes.add(idFila);
      _aplicadosPendientes
          .removeWhere((f) => '${f['id']}' == idFila);
      if (!mounted) return;
      // F2E-29: la fila se oculta, pero el aviso dice la
      // verdad temporal — la retirada se LEVANTA en cada
      // teléfono al sincronizar; aún no es un hecho en
      // los demás.
      mostrarSnack(context,
          'Retirada pedida: se levanta en cada teléfono '
          'al sincronizar.');
      await _cargar();
    } finally {
      _quitandoIds.remove(idFila);
    }
  }

  /// ¿El panel reconoce este id como persona de Clientes
  /// (cliente del espejo o invitado vivo)? Se lee fresco al
  /// confirmar. La validación protege del error de dedo al
  /// teclear el id a mano (que el id exista como cliente o
  /// invitado); ya no protege de colisiones entre dominios:
  /// con tipo_objetivo declarado, eso es inocuo.
  /// 1.49 (A10-04·h): la comprobación resuelve SOLO el id
  /// tecleado (antes: padrón entero + hasta 500 invitados
  /// para construir el conjunto y mirar un contains). Se
  /// conservan las lentes del conjunto de antes: cliente
  /// ACTIVO (listaClientes sale de mirrorPorEstado 'activo':
  /// estado 'activo' o sin estado) o invitado NO convertido
  /// (la exclusión de personasCandadoFiltradas); y el
  /// respaldo histórico si la lectura del espejo falla: la
  /// existencia del id en el espejo, sin lente de estado.
  Future<bool> _esPersonaConocida(String objetivo) async {
    final idNum = int.tryParse(objetivo);
    if (idNum != null) {
      try {
        final c = await clientePorId(idNum);
        if (c != null &&
            (c['estado'] == 'activo' || c['estado'] == null)) {
          return true;
        }
      } catch (_) {
        // Respaldo: existencia en el espejo, tal cual.
        try {
          if (await clientePorId(idNum) != null) return true;
        } catch (_) {}
      }
    }
    try {
      final det = await InvitadosService().detalle(objetivo);
      if (det.id == objetivo && det.estado != 'convertido') {
        return true;
      }
    } catch (_) {
      // Sin invitado legible con ese id: no es conocido
      // por esta vía (como cuando la lista venía sin él).
    }
    return false;
  }

  Future<void> _abrirBuscadorPersona() async {
    final sel = await showDialog<PersonaCandado>(
      context: context,
      builder: (_) => const _BuscadorPersonaCandado(),
    );
    if (sel == null || !mounted) return;
    setState(() => _personaElegida = sel);
  }

  @override
  Widget build(BuildContext context) {
    // C-1 (cierre 1.23): app derivada del objetivo elegido
    // cuando el servidor no acepta otra (regla D); null = el
    // selector de app queda libre (alcances «app» y «global»).
    final appForzada = appForzadaCandado(
        alcance: _alcance, rol: _rol, personaTipo: _personaTipo);
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Candado de acceso'),
        body: const Center(
            child: Text('Solo el dueño puede gestionar el candado.')),
      );
    }
    return Scaffold(
      appBar: appBarIron( 'Candado de acceso'),
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando candados…')
          : _falloCarga
              ? EstadoError(
                  titulo: 'No se pudieron cargar los candados',
                  detalle:
                      'La lectura local falló; puede haber candados activos que no se ven.',
                  onReintentar: _cargar,
                )
              : ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                // 1.36 CAMPO C-1: el estado abre la pantalla
                // (tarjeta protagonista); sin candados no hay
                // sección de activos que pintar (regla de
                // Jc: lo que está en cero no aparece).
                _tarjetaEstado(context),
                if (_activos.isNotEmpty) ...[
                  const EncabezadoSeccion(
                      titulo: 'Candados activos'),
                  for (final f in _activos)
                    _tarjetaCandadoActivo(context, f),
                ],
                const EncabezadoSeccion(titulo: 'Aplicar un candado'),
                Tarjeta(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1.36 CAMPO C-1: cabecera propia del
                      // formulario — deja de leerse como una
                      // caja genérica de campos sueltos.
                      Row(
                        children: [
                          IconoModuloBadge.naranja(
                              Icons.lock_rounded),
                          const SizedBox(width: AppEspacio.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Elige el alcance: a quién se le '
                                  'pausa el acceso.',
                                  style: AppTexto.secundario.copyWith(
                                      color: AppColores
                                          .textoSecundario(context)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppEspacio.lg),
                      SelectorIronForm<String>(
                        valorInicial: _alcance,
                        etiqueta: 'Alcance',
                        opciones: const [
                          OpcionSelector('global', 'Todos (ambas apps)'),
                          OpcionSelector('app', 'Una app'),
                          OpcionSelector('rol', 'Por rol'),
                          OpcionSelector('persona', 'Una persona'),
                        ],
                        alCambiar: (v) =>
                            setState(() => _alcance = v ?? 'global'),
                      ),
                      if (_alcance != 'global') ...[
                        const SizedBox(height: AppEspacio.md),
                        SelectorIronForm<String>(
                          // C-1: con app derivada, la llave
                          // fuerza el remontaje al cambiar el
                          // objetivo y el selector queda
                          // deshabilitado con el valor forzado.
                          key: ValueKey(
                              'app-candado-${appForzada ?? 'libre'}'),
                          valorInicial: appForzada ?? _app,
                          etiqueta: appForzada == null
                              ? 'App'
                              : 'App (fijada)',
                          textoAyuda: appForzada == null
                              ? null
                              : 'Fijada por el tipo de objetivo '
                                  'elegido arriba.',
                          opciones: const [
                            OpcionSelector('ambas', 'Ambas apps'),
                            OpcionSelector('gestion', 'Solo Gestión'),
                            OpcionSelector('clientes', 'Solo Clientes'),
                          ],
                          alCambiar: appForzada == null
                              ? (v) =>
                                  setState(() => _app = v ?? 'ambas')
                              : null,
                        ),
                      ],
                      if (_alcance == 'rol') ...[
                        const SizedBox(height: AppEspacio.md),
                        SelectorIronForm<String>(
                          valorInicial: _rol,
                          etiqueta: 'Rol',
                          opciones: const [
                            OpcionSelector('entrenador', 'Entrenadores'),
                            OpcionSelector('cliente', 'Clientes'),
                            OpcionSelector('invitado', 'Invitados'),
                          ],
                          alCambiar: (v) =>
                              setState(() => _rol = v ?? 'entrenador'),
                        ),
                      ],
                      if (_alcance == 'persona') ...[
                        const SizedBox(height: AppEspacio.md),
                        SelectorIronForm<String>(
                          valorInicial: _personaTipo,
                          etiqueta: 'Tipo de persona',
                          opciones: const [
                            OpcionSelector('entrenador', 'Entrenador (Gestión)'),
                            OpcionSelector('cliente', 'Cliente o invitado (Clientes)'),
                          ],
                          // 1.39 (corr139-g6b · G6-03 pata 3):
                          // cambiar el tipo de persona descarta
                          // la elegida en el buscador: el
                          // objetivo pasa a salir del selector
                          // de entrenador o del id manual y la
                          // selección anterior no debe seguir
                          // nombrándose en la confirmación.
                          alCambiar: (v) => setState(() {
                              _personaTipo = v ?? 'entrenador';
                              _personaElegida = null;
                            }),
                        ),
                        const SizedBox(height: AppEspacio.md),
                        if (_personaTipo == 'entrenador') ...[
                          SelectorIronForm<String>(
                            valorInicial: _personaTid,
                            etiqueta: 'Entrenador',
                            opciones: [
                              for (final e in _entrenadores)
                                OpcionSelector(e.tid, e.nombre),
                            ],
                            alCambiar: (v) =>
                                setState(() => _personaTid = v),
                          ),
                          // 1.36 H-C1 (136-456): sin
                          // entrenadores en la meta, el
                          // selector no queda vacío mudo.
                          if (_entrenadores.isEmpty) ...[
                            const SizedBox(height: AppEspacio.sm),
                            Text(
                              'Aún sin datos de entrenadores: '
                              'sincroniza y vuelve a intentarlo.',
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.textoSecundario(
                                      context)),
                            ),
                          ],
                        ]
                        else ...[
                          if (!_idManual) ...[
                            InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Cliente o invitado',
                                border: OutlineInputBorder(),
                              ),
                              child: InkWell(
                                onTap: _abrirBuscadorPersona,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _personaElegida == null
                                            ? 'Toca para buscar por nombre…'
                                            : _personaElegida!.nombre,
                                        style: _personaElegida == null
                                            ? AppTexto.secundario.copyWith(
                                                color: AppColores
                                                    .textoSecundario(
                                                        context))
                                            : AppTexto.cuerpo,
                                      ),
                                    ),
                                    if (_personaElegida != null)
                                      Text(
                                        _personaElegida!.esInvitado
                                            ? 'Invitado'
                                            : 'Cliente '
                                                '#${_personaElegida!.id}',
                                        style: AppTexto.metadato.copyWith(
                                            color: AppColores
                                                .textoSecundario(context)),
                                      ),
                                    const SizedBox(width: AppEspacio.sm),
                                    if (_personaElegida != null)
                                      IconButton(
                                        icon: const Icon(
                                            Icons.close_rounded),
                                        tooltip: 'Quitar selección',
                                        onPressed: () => setState(
                                            () => _personaElegida = null),
                                      )
                                    else
                                      const Icon(Icons.search_rounded),
                                  ],
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                // 1.39 (corr139-g6b · G6-03
                                // pata 3): pasar a id manual
                                // también descarta la persona
                                // elegida en el buscador.
                                onPressed: () => setState(() {
                                      _idManual = true;
                                      _personaElegida = null;
                                    }),
                                child: const Text(
                                    '¿No aparece? Escribir el id a mano'),
                              ),
                            ),
                          ] else ...[
                            CampoTexto(
                              controller: _idManualCtrl,
                              etiqueta:
                                  'Id del cliente o invitado (el de su ficha)',
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () =>
                                    setState(() => _idManual = false),
                                child: const Text('Volver al buscador'),
                              ),
                            ),
                          ],
                        ],
                      ],
                      const SizedBox(height: AppEspacio.md),
                      CampoTexto(
                        controller: _mensajeCtrl,
                        etiqueta: 'Mensaje que verán (opcional)',
                      ),
                      const SizedBox(height: AppEspacio.md),
                      SelectorIronForm<int>(
                        valorInicial: _horasCaducidad,
                        etiqueta: 'Caducidad',
                        opciones: const [
                          OpcionSelector(0, 'Sin caducidad'),
                          OpcionSelector(1, '1 hora'),
                          OpcionSelector(4, '4 horas'),
                          OpcionSelector(24, '24 horas'),
                        ],
                        alCambiar: (v) =>
                            setState(() => _horasCaducidad = v ?? 0),
                      ),
                      const SizedBox(height: AppEspacio.lg),
                      BotonPrimario(
                        texto: 'Aplicar candado',
                        icono: Icons.lock_rounded,
                        cargando: _guardando,
                        onPressed: _guardando ? null : _crear,
                      ),
                      const SizedBox(height: AppEspacio.md),
                      // 1.36 CAMPO C-1: la explicación de la
                      // mecánica vive al pie del formulario
                      // (era el párrafo suelto que abría la
                      // pantalla): pausa sin cerrar sesiones,
                      // retención en el servidor y salida
                      // automática al quitar el candado.
                      Text(
                        'Pausa temporal del acceso sin cerrar '
                        'sesiones. El candado llega a cada '
                        'teléfono cuando sincroniza; el servidor '
                        'además retiene las operaciones de quien '
                        'esté pausado, y al quitar el candado '
                        'salen solas.',
                        style: AppTexto.metadato.copyWith(
                            color: AppColores.textoSecundario(
                                context)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// 1.23 (C-1, cierre): app que el servidor ACEPTA para el
/// candado según su objetivo — la misma derivación que hace
/// el bot. Regla D del diseño tipo_objetivo: un objetivo de
/// dominio telegram (entrenador) solo admite app «gestion» (o
/// «ambas», pero el panel fuerza la precisa); un objetivo de
/// dominio cliente/invitado solo admite «clientes». Dejarla
/// libre producía candados que la UI anunciaba como aplicados
/// y el servidor rechazaba en silencio. Devuelve null cuando
/// ningún dominio ata la app (alcances «app» y «global») y el
/// selector queda libre.
String? appForzadaCandado({
  required String alcance,
  required String rol,
  required String personaTipo,
}) {
  switch (alcance) {
    case 'persona':
      return personaTipo == 'entrenador' ? 'gestion' : 'clientes';
    case 'rol':
      return rol == 'entrenador' ? 'gestion' : 'clientes';
    default:
      return null;
  }
}

/// 1.23: dominio explícito del objetivo de un candado de
/// alcance «persona» (protocolo tipo_objetivo, diseño aprobado
/// por Argón). El panel conoce el dominio al crear:
/// - entrenador → 'telegram';
/// - persona del buscador → 'invitado' o 'cliente' según su
///   clase (PersonaCandado.esInvitado);
/// - id escrito a mano → el de cliente es numérico y el de
///   invitado es un uuid: se distingue por la forma del texto.
/// (El antiguo objetivoCandadoColisiona se retiró: con el
/// dominio declarado, la colisión numérica entre dominios es
/// estructuralmente inocua.)
String tipoObjetivoCandado({
  required String personaTipo,
  required bool esInvitado,
  required bool idManual,
  required String objetivo,
}) {
  if (personaTipo == 'entrenador') return 'telegram';
  if (!idManual) return esInvitado ? 'invitado' : 'cliente';
  return RegExp(r'^\d+$').hasMatch(objetivo.trim())
      ? 'cliente'
      : 'invitado';
}

/// Persona elegible para un candado de alcance «persona» en la
/// app de Clientes: un cliente del espejo local o un invitado de
/// la bandeja. El `id` es EXACTAMENTE el objetivo que evalúa el
/// servidor (cliente_id o invitado_id, como texto).
class PersonaCandado {
  final String id;
  final String nombre;
  final bool esInvitado;
  final String detalle;

  const PersonaCandado({
    required this.id,
    required this.nombre,
    required this.esInvitado,
    required this.detalle,
  });
}

// 1.49 (A10-02·h): patrones compilados una vez y memo de
// resultados — la normalización y los dígitos son funciones
// puras del texto: con el mismo texto, el mismo resultado,
// sin rehacer 7 replaceAll ni el RegExp por fila en cada
// tecla del buscador. Memos acotados (al pasar de 2000 se
// vacían; un texto editado entra como clave nueva).
final _reTildesCandado = RegExp(r'[áéíóúüñ]');
final _reNoDigitosCandado = RegExp(r'[^0-9]');
const _sinTildeCandado = {
  'á': 'a',
  'é': 'e',
  'í': 'i',
  'ó': 'o',
  'ú': 'u',
  'ü': 'u',
  'ñ': 'n',
};
final Map<String, String> _normCandadoCache = {};
final Map<String, String> _digitosCandadoCache = {};

/// Normalización de búsqueda de la casa (la misma de
/// negocio._norm): minúsculas y sin tildes ni ñ.
String _normCandado(String s) {
  final hit = _normCandadoCache[s];
  if (hit != null) return hit;
  // Una sola pasada con mapa (antes: 7 replaceAll en cadena;
  // las fuentes son caracteres distintos y los destinos no
  // son fuentes: el resultado es el mismo).
  final n = s
      .toLowerCase()
      .trim()
      .replaceAllMapped(_reTildesCandado, (m) => _sinTildeCandado[m[0]]!);
  if (_normCandadoCache.length >= 2000) _normCandadoCache.clear();
  _normCandadoCache[s] = n;
  return n;
}

/// Solo los dígitos de un texto: así un teléfono o un id
/// pegado con espacios, guiones o prefijo +53 encuentra su
/// fila igual (delta del panel, H2).
String _digitosCandado(String s) {
  final hit = _digitosCandadoCache[s];
  if (hit != null) return hit;
  final d = s.replaceAll(_reNoDigitosCandado, '');
  if (_digitosCandadoCache.length >= 2000) _digitosCandadoCache.clear();
  _digitosCandadoCache[s] = d;
  return d;
}

/// Une clientes e invitados en la lista del buscador y filtra
/// por la consulta (nombre normalizado; teléfono e id por sus
/// dígitos). Un invitado ya convertido NO entra: su identidad
/// viva es la de cliente y se le bloquea desde la lista de
/// clientes.
List<PersonaCandado> personasCandadoFiltradas({
  required List<Map<String, dynamic>> clientes,
  required List<InvitadoResumen> invitados,
  required String consulta,
}) {
  final q = _normCandado(consulta);
  final qDigitos = _digitosCandado(consulta);
  bool coincide(String nombre, String telefono, String id) {
    if (q.isEmpty) return true;
    if (_normCandado(nombre).contains(q)) return true;
    if (qDigitos.length >= 3) {
      final telDigitos = _digitosCandado(telefono);
      // En las dos direcciones: la consulta puede venir con el
      // prefijo 53 pegado (la fila guarda los 8 dígitos limpios)
      // o la fila puede traerlo y la consulta no.
      if (telDigitos.contains(qDigitos) ||
          (telDigitos.length >= 7 && qDigitos.contains(telDigitos))) {
        return true;
      }
      final idDigitos = _digitosCandado(id);
      if (idDigitos == qDigitos) return true;
      // 20×20 T4 · S13-32: el id también se encuentra por
      // su principio y sin ceros a la izquierda (antes solo
      // casaba exacto: un id parcial o con ceros no
      // encontraba, mientras el teléfono sí buscaba por
      // trozos). El selector lista CANDIDATAS — con el
      // teléfono en el detalle (S13-33) — y el bloqueo se
      // aplica a la fila tocada, nunca a la búsqueda.
      final idSinCeros = idDigitos.replaceFirst(RegExp(r'^0+'), '');
      final qSinCeros = qDigitos.replaceFirst(RegExp(r'^0+'), '');
      if (idSinCeros.isNotEmpty &&
          qSinCeros.isNotEmpty &&
          idSinCeros.startsWith(qSinCeros)) {
        return true;
      }
    }
    return false;
  }

  final res = <PersonaCandado>[];
  for (final c in clientes) {
    final id = '${c['id'] ?? ''}';
    if (id.isEmpty) continue;
    final nombre = '${c['nombre'] ?? id}';
    final tel = '${c['telefono'] ?? c['movil'] ?? ''}';
    if (!coincide(nombre, tel, id)) continue;
    // 20×20 T4 · S13-33: el detalle enseña el teléfono —
    // es el dato que desambigua entre nombres iguales y
    // confirma que la ficha señalada es la buscada.
    final telLimpio = tel.trim();
    res.add(PersonaCandado(
      id: id,
      nombre: nombre,
      esInvitado: false,
      detalle: telLimpio.isEmpty ? 'Cliente #$id' : 'Cliente #$id · $telLimpio',
    ));
  }
  for (final inv in invitados) {
    if (inv.id.isEmpty || inv.estado == 'convertido') continue;
    if (!coincide(inv.nombre, inv.telefono, inv.id)) continue;
    final telInv = inv.telefono.trim();
    res.add(PersonaCandado(
      id: inv.id,
      nombre: inv.nombre,
      esInvitado: true,
      detalle: telInv.isEmpty ? 'Invitado' : 'Invitado · $telInv',
    ));
  }
  return res;
}

/// Buscador de persona para el candado: clientes desde el espejo
/// local (al instante, sin conexión) e invitados desde la bandeja
/// (RPC; si falla, se avisa dentro del propio diálogo y los
/// clientes siguen disponibles).
class _BuscadorPersonaCandado extends StatefulWidget {
  const _BuscadorPersonaCandado();

  @override
  State<_BuscadorPersonaCandado> createState() =>
      _BuscadorPersonaCandadoState();
}

class _BuscadorPersonaCandadoState
    extends State<_BuscadorPersonaCandado> {
  final _filtro = TextEditingController();
  List<Map<String, dynamic>> _clientes = [];
  List<InvitadoResumen> _invitados = [];
  bool _cargandoClientes = true;
  bool _invitadosError = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _filtro.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final clientes = await listaClientes('');
      if (mounted) {
        setState(() {
          _clientes = clientes;
          _cargandoClientes = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _cargandoClientes = false);
    }
    try {
      final invitados =
          await InvitadosService().listar(filtro: 'todos', limite: 500);
      if (mounted) setState(() => _invitados = invitados);
    } catch (_) {
      if (mounted) setState(() => _invitadosError = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibles = personasCandadoFiltradas(
      clientes: _clientes,
      invitados: _invitados,
      consulta: _filtro.text,
    );
    // 1.36 H-C1 (136-457): el alto ya no es 440 fijo —
    // es como máximo el 65 % de la pantalla (en alturas
    // cortas o apaisado el diálogo ya no desborda).
    final altoPantalla = MediaQuery.of(context).size.height;
    return DialogoApp(
      titulo: 'Buscar cliente o invitado',
      iconoTitulo: Icons.person_search_rounded,
      contenido: SizedBox(
        width: double.maxFinite,
        height: altoPantalla * 0.65 < 440 ? altoPantalla * 0.65 : 440,
        child: Column(
          children: [
            TextField(
              controller: _filtro,
              autofocus: true,
              decoration: const InputDecoration(
                // F2E-30: etiqueta visible, no solo hint.
                labelText: 'Buscar persona',
                hintText: 'Nombre, teléfono o id',
                prefixIcon: Icon(Icons.search_rounded),
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppEspacio.sm),
            Expanded(
              child: _cargandoClientes
                  ? const EstadoCargando(texto: 'Cargando personas…')
                  // 1.49 (A10-02·h): ListView.builder — antes se
                  // construían TODAS las filas del padrón en
                  // cada tecla; ahora solo las del viewport.
                  // Mismos hijos, en el mismo orden: el aviso
                  // de invitados (si lo hay) va primero y el
                  // estado vacío ocupa el hueco de la lista.
                  : ListView.builder(
                      itemCount: (_invitadosError ? 1 : 0) +
                          (visibles.isEmpty ? 1 : visibles.length),
                      itemBuilder: (context, i) {
                        if (_invitadosError && i == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(
                                bottom: AppEspacio.sm),
                            child: Text(
                              'Invitados no disponibles sin conexión: '
                              'se muestran solo los clientes.',
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.textoSecundario(
                                      context)),
                            ),
                          );
                        }
                        final j = _invitadosError ? i - 1 : i;
                        if (visibles.isEmpty) {
                          return EstadoVacio(
                            icono: Icons.person_off_rounded,
                            // F2E-30: el vacío distingue
                            // «falló la carga» de «nadie
                            // coincide».
                            titulo: _clientes.isEmpty
                                ? 'No se pudo cargar la lista'
                                : 'Nadie con ese criterio',
                            subtitulo: _clientes.isEmpty
                                ? 'La lista de clientes no se '
                                    'pudo leer en este teléfono: '
                                    'cierra y vuelve a abrir el '
                                    'buscador, o usa la vía manual '
                                    'del id.'
                                : 'Prueba con otro nombre o usa '
                                    'la vía manual del id.',
                          );
                        }
                        final p = visibles[j];
                        return ListTile(
                          leading: Icon(p.esInvitado
                              ? Icons.person_outline_rounded
                              : Icons.person_rounded),
                          title: Text(p.nombre),
                          subtitle: Text(p.detalle),
                          onTap: () => Navigator.pop(context, p),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }
}
