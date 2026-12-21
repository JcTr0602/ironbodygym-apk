// lib/ui/horario_gym.dart
// v1.3.9 Sprint 4 (#10): horario del gym configurable.
// Guarda en Supabase (public.gym_horarios) + caché local.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:convert';
import '../app_log.dart';
import '../auth.dart';
import '../errores_sync.dart';
import '../turnos_resolucion.dart';
import 'app_bar.dart';
import 'diseno.dart';
import 'componentes.dart';

/// P-GES-61: el parser HH:MM ÚNICO del horario del gym.
/// Acepta 'HH:MM' y el 'HH:MM:SS' del tipo TIME de
/// Postgres; valida rangos (hora 0..23, minuto/segundo
/// 0..59). Devuelve minutos desde medianoche o null si el
/// texto no es una hora válida — antes cada sitio parseaba
/// por su cuenta (substring en fromJson, tryParse suelto
/// en la validación y en aplicarHorarioAFranjas) y un
/// '25:99' colaba como 1599 minutos.
int? minutosDeHhMm(String? hhmm) {
  if (hhmm == null) return null;
  final partes = hhmm.trim().split(':');
  if (partes.length < 2 || partes.length > 3) return null;
  final h = int.tryParse(partes[0]);
  final m = int.tryParse(partes[1]);
  final s = partes.length == 3 ? int.tryParse(partes[2]) : 0;
  if (h == null || m == null || s == null) return null;
  if (h < 0 || h > 23 || m < 0 || m > 59 || s < 0 || s > 59) {
    return null;
  }
  return h * 60 + m;
}

/// P-GES-61: la forma canónica 'HH:MM' de una hora, por el
/// parser único; null si no es una hora válida.
String? normalizarHhMm(String? v) {
  final min = minutosDeHhMm(v);
  return min == null ? null : horaMinutosLinea(min);
}

class DiaHorario {
  final int diaSemana; // 1=Lun ... 7=Dom
  final String nombre;
  bool abierto;
  String? apertura1;
  String? cierre1;
  String? apertura2;
  String? cierre2;

  DiaHorario({
    required this.diaSemana,
    required this.nombre,
    this.abierto = true,
    this.apertura1,
    this.cierre1,
    this.apertura2,
    this.cierre2,
  });

  factory DiaHorario.fromJson(
      Map<String, dynamic> j, String nombre) {
    // P-GES-61: las horas se normalizan con el parser
    // único (TIME '06:00:00' → '06:00'; basura → null, no
    // un substring que pintaba cualquier cosa como hora).
    String? fmt(dynamic v) =>
        v == null ? null : normalizarHhMm('$v');

    return DiaHorario(
      diaSemana: (j['dia_semana'] as num?)?.toInt() ?? 1,
      nombre: nombre,
      abierto: j['abierto'] == true,
      apertura1: fmt(j['apertura_1']),
      cierre1: fmt(j['cierre_1']),
      apertura2: fmt(j['apertura_2']),
      cierre2: fmt(j['cierre_2']),
    );
  }

  Map<String, dynamic> toJson() => {
        'dia_semana': diaSemana,
        'abierto': abierto,
        'apertura_1': abierto ? apertura1 : null,
        'cierre_1': abierto ? cierre1 : null,
        'apertura_2': abierto ? apertura2 : null,
        'cierre_2': abierto ? cierre2 : null,
      };
}

const _nombresDiasHorario = [
  '',
  'Lunes',
  'Martes',
  'Miércoles',
  'Jueves',
  'Viernes',
  'Sábado',
  'Domingo'
];

/// v1.6.0: texto compacto del horario CANÓNICO del gym (fuente
/// única: esta pantalla lo edita; el resto solo lo lee). Agrupa
/// días seguidos con la misma franja. Función pura, testeable.
/// Ej.: «Lun–Vie 06:00–12:00 y 14:00–20:00 · Sáb 07:00–12:00 ·
/// Dom cerrado». Devuelve '' si no hay 7 días.
String textoHorarioCanonico(List<DiaHorario> dias) {
  if (dias.length != 7) return '';
  const cortos = ['', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
  String franjas(DiaHorario d) {
    if (!d.abierto) return 'cerrado';
    final partes = <String>[];
    if (d.apertura1 != null && d.cierre1 != null) {
      partes.add('${d.apertura1}–${d.cierre1}');
    }
    if (d.apertura2 != null && d.cierre2 != null) {
      partes.add('${d.apertura2}–${d.cierre2}');
    }
    // P-GES-61: un día ABIERTO sin ninguna franja completa
    // es un horario INCOMPLETO, nunca «cerrado» — llamarlo
    // cerrado mentía sobre el día (el gym abre; le faltan
    // las horas).
    return partes.isEmpty
        ? 'abierto · horario incompleto'
        : partes.join(' y ');
  }

  final ordenados = [...dias]
    ..sort((a, b) => a.diaSemana.compareTo(b.diaSemana));
  final grupos = <String>[];
  var i = 0;
  while (i < ordenados.length) {
    final f = franjas(ordenados[i]);
    var j = i;
    while (j + 1 < ordenados.length && franjas(ordenados[j + 1]) == f) {
      j++;
    }
    final desde = cortos[ordenados[i].diaSemana.clamp(1, 7)];
    final hasta = cortos[ordenados[j].diaSemana.clamp(1, 7)];
    grupos.add(i == j ? '$desde $f' : '$desde–$hasta $f');
    i = j + 1;
  }
  return grupos.join(' · ');
}

/// P-GES-61, PURO: normaliza una semana de horario a
/// 1..7 — exactamente un día por dia_semana 1..7, ordenada
/// de lunes a domingo. Si falta un día, sobra uno o hay un
/// dia_semana fuera de rango o duplicado, devuelve null:
/// una semana a medias NO es un horario (antes bastaba
/// `length == 7` y dos filas del lunes con ningún miércoles
/// pasaban por semana completa).
List<DiaHorario>? normalizarSemanaHorario(List<DiaHorario> crudos) {
  final porDia = <int, DiaHorario>{};
  for (final d in crudos) {
    if (d.diaSemana < 1 || d.diaSemana > 7) return null;
    if (porDia.containsKey(d.diaSemana)) return null;
    porDia[d.diaSemana] = d;
  }
  if (porDia.length != 7) return null;
  return [for (var i = 1; i <= 7; i++) porDia[i]!];
}

/// P-GES-61: el origen de la foto que trae un
/// [ResultadoHorarioGym].
enum OrigenHorarioGym { servidor, cache, ninguno }

/// P-GES-61: el resultado TIPADO del cargador único del
/// horario del gym. [dias] es la mejor foto normalizada
/// (la del servidor si llegó; si no, la de caché; si no,
/// vacía) y [diasServidor]/[diasCache] conservan cada
/// fuente por separado: la pantalla los necesita para
/// DECLARAR el conflicto cuando el servidor trae otra
/// versión mientras el dueño edita la suya.
class ResultadoHorarioGym {
  final List<DiaHorario> dias;
  final OrigenHorarioGym origen;
  final List<DiaHorario>? diasServidor;
  final List<DiaHorario>? diasCache;

  /// El refresco del servidor se intentó y falló (o trajo
  /// una semana no normalizable): lo pintado es la copia.
  final bool refrescoFallo;

  const ResultadoHorarioGym({
    required this.dias,
    required this.origen,
    required this.diasServidor,
    required this.diasCache,
    required this.refrescoFallo,
  });

  /// Semana completa y normalizada 1..7.
  bool get completo => dias.length == 7;
}

List<DiaHorario>? _diasDesdeFilas(dynamic filas) {
  if (filas is! List) return null;
  try {
    final crudos = <DiaHorario>[];
    for (final e in filas) {
      final m = Map<String, dynamic>.from(e as Map);
      // 20×20 T3 · S10 m034-01/m034-02: el día se valida
      // ESTRICTO — un dia_semana ausente ya no se
      // convierte en lunes ni uno fuera de rango se
      // clamp a lunes/domingo: la FUENTE entera queda
      // marcada inválida (null) y el cargador la trata
      // como no-cargada, no como un horario disfrazado.
      final dsCrudo = m['dia_semana'];
      if (dsCrudo is! num) return null;
      final ds = dsCrudo.toInt();
      if (ds < 1 || ds > 7) return null;
      crudos.add(DiaHorario.fromJson(m, _nombresDiasHorario[ds]));
    }
    return normalizarSemanaHorario(crudos);
  } catch (_) {
    return null;
  }
}

/// 1.49 (A9d-11): la clave de la caché del horario, ÚNICA
/// (antes literal repetido en la escritura libre, en la
/// lectura del cargador y como constante de la pantalla).
const kCacheHorariosGymKey = 'cache_horarios_gym';

Future<void> _escribirCacheHorarioGym(List<DiaHorario> dias) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(kCacheHorariosGymKey,
      jsonEncode(dias.map((d) => d.toJson()).toList()));
}

/// P-GES-61: el CARGADOR ÚNICO del horario del gym. Toda
/// lectura del horario (la pantalla, la vista previa del
/// cliente, los invitados, la siembra de franjas) pasa por
/// aquí: caché local «cache_horarios_gym» primero —avisada
/// por [alTenerCache] en cuanto está, para pintar sin
/// esperar a la red— y refresco por la RPC
/// «obtener_horarios» después (timeout 12 s, autoauditoría
/// 1.22 #2). Cada fuente se normaliza a semana 1..7 con
/// [normalizarSemanaHorario]; una fuente que no normaliza
/// no cuenta como dato. Las lecturas son inyectables para
/// tests; por defecto, SharedPreferences y Supabase.
Future<ResultadoHorarioGym> cargarHorarioGymUnico({
  bool incluirServidor = true,
  void Function(List<DiaHorario> diasCache)? alTenerCache,
  Future<String?> Function()? leerCacheCruda,
  Future<dynamic> Function()? leerServidorCrudo,
}) async {
  List<DiaHorario>? diasCache;
  try {
    final raw = leerCacheCruda != null
        ? await leerCacheCruda()
        : (await SharedPreferences.getInstance())
            .getString(kCacheHorariosGymKey);
    if (raw != null && raw.isNotEmpty) {
      diasCache = _diasDesdeFilas(jsonDecode(raw));
    }
  } catch (_) {
    diasCache = null;
  }
  if (diasCache != null) alTenerCache?.call(diasCache);

  List<DiaHorario>? diasServidor;
  var refrescoFallo = false;
  if (incluirServidor) {
    try {
      // Autoauditoría 1.22 #2: lectura con timeout (12 s).
      final res = leerServidorCrudo != null
          ? await leerServidorCrudo()
          : await Supabase.instance.client
              .rpc('obtener_horarios')
              .timeout(const Duration(seconds: 12));
      diasServidor = _diasDesdeFilas(res);
      if (diasServidor == null) refrescoFallo = true;
    } catch (_) {
      refrescoFallo = true;
    }
  }
  return ResultadoHorarioGym(
    dias: diasServidor ?? diasCache ?? const [],
    origen: diasServidor != null
        ? OrigenHorarioGym.servidor
        : diasCache != null
            ? OrigenHorarioGym.cache
            : OrigenHorarioGym.ninguno,
    diasServidor: diasServidor,
    diasCache: diasCache,
    refrescoFallo: refrescoFallo,
  );
}

/// v1.6.0: carga el horario canónico del gym (fuente única:
/// esta pantalla lo edita; el resto solo lo lee). P-GES-61:
/// pasa por el cargador único [cargarHorarioGymUnico];
/// devuelve [] si no se pudo cargar de ninguna fuente.
Future<List<DiaHorario>> cargarHorarioCanonico() async {
  final r = await cargarHorarioGymUnico();
  if (r.diasServidor != null) {
    try {
      await _escribirCacheHorarioGym(r.diasServidor!);
    } catch (_) {}
  }
  // 1.25 T30: el horario cargado manda también en las franjas
  // de turno de este teléfono.
  if (r.completo) aplicarHorarioAFranjas(r.dias);
  return r.dias;
}

/// 1.25 T30: vuelca el horario canónico en las ventanas de
/// franja de turnos (turnos_resolucion): bloque 1 = mañana,
/// bloque 2 = tarde; día cerrado o bloque incompleto/invertido
/// = esa franja no existe ese día. Sin esto, editar el horario
/// no movía ningún turno (las franjas eran constantes).
void aplicarHorarioAFranjas(List<DiaHorario> dias) {
  if (dias.length != 7) return;
  ({int inicio, int fin})? ventana(String? ap, String? ci) {
    // P-GES-61: por el parser HH:MM único.
    final i = minutosDeHhMm(ap);
    final f = minutosDeHhMm(ci);
    if (i == null || f == null || f <= i) return null;
    return (inicio: i, fin: f);
  }

  fijarVentanasDesdeHorarioGym({
    for (final d in dias)
      d.diaSemana: (
        // 1.36 H-B3 (136-788): el contrato de turnos
        // prohíbe domingo (sin franjas) y tarde de sábado —
        // ventanaFranja aplica esa guarda a las constantes
        // de fábrica pero NO al mapa sembrado, así que aquí
        // se fuerza null: el horario del gym puede abrir
        // domingo, pero no crea franjas de turno.
        manana: (d.abierto && d.diaSemana != 7)
            ? ventana(d.apertura1, d.cierre1)
            : null,
        tarde: (d.abierto && d.diaSemana != 6 && d.diaSemana != 7)
            ? ventana(d.apertura2, d.cierre2)
            : null,
      ),
  });
}

/// Siembra las franjas SOLO desde la caché local del horario
/// (sin red): la llama Home al arrancar para que la resolución
/// de turnos nazca ya con el horario guardado en este teléfono.
/// El refresco con red llega por cargarHorarioCanonico().
Future<void> sembrarFranjasDesdeCacheHorario() async {
  // P-GES-61: también por el cargador único, solo caché.
  final r = await cargarHorarioGymUnico(incluirServidor: false);
  if (r.diasCache != null) aplicarHorarioAFranjas(r.diasCache!);
}

class HorarioGym extends StatefulWidget {
  const HorarioGym({super.key});

  @override
  State<HorarioGym> createState() =>
      _HorarioGymState();
}

class _HorarioGymState extends State<HorarioGym> {
  bool _cargando = true;
  bool _guardando = false;
  List<DiaHorario> _dias = [];
  // 1.36 H-B3 (136-789): el refresco de red falló y lo que
  // se ve es la copia guardada — se dice con un chip (antes
  // la caché se pintaba como si fuera el dato fresco).
  bool _refrescoFallo = false;
  // P-GES-61: la versión del servidor que llegó mientras
  // el dueño editaba la suya y DIFIERE de la cargada. Se
  // DECLARA (banner) y NO se aplica ni se guarda en caché
  // hasta que el dueño elija: su copia jamás se sobrescribe
  // en silencio, y guardar con el conflicto pendiente lo
  // vuelve a declarar antes de la RPC.
  List<DiaHorario>? _conflictoServidor;
  // 20×20 T3 · S10 m037b-02: el dueño eligió «Seguir con
  // la mía» — el conflicto deja de ofrecer acciones pero
  // la ELECCIÓN queda visible (banda de una línea) hasta
  // que el guardado la consume; antes el aviso se
  // ocultaba y nada recordaba que el servidor tiene otra
  // versión.
  bool _conflictoResueltoLocal = false;
  // 1.36 H-B3 (136-784): el error de validación/guardado
  // vive inline y señala el día implicado (con scroll
  // hasta su tarjeta y resaltado).
  String? _errorGuardado;
  int? _diaConError;
  final _clavesDia = <int, GlobalKey>{};

  // 1.25 T89: firma del horario tal como se cargó (y
  // tras cada guardado): salir con la firma distinta
  // pide confirmación, como en el editor del patrón.
  String _firmaCargada = '';

  String get _firmaActual =>
      jsonEncode(_dias.map((d) => d.toJson()).toList());

  bool get _hayCambios =>
      _dias.length == 7 && _firmaActual != _firmaCargada;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  /// P-GES-61: escribir la caché local del horario, en su
  /// propio paso (separado de la RPC: ver _guardar).
  // 1.49 (A9d-11): la escritura es la compartida
  // _escribirCacheHorarioGym (mismo cuerpo, misma clave).
  Future<void> _escribirCache(List<DiaHorario> dias) =>
      _escribirCacheHorarioGym(dias);

  // 1.50 (A9d-17): generación de carga — un guardado
  // COMPLETADO invalida la carga en vuelo: su foto del
  // servidor es anterior al guardado y no puede pisar ni
  // la pantalla ni la caché (residuo de P-GES-61: con el
  // guardado hecho, _hayCambios ya es false y la guarda
  // de ediciones no frenaba la foto vieja).
  int _genCarga = 0;

  Future<void> _cargar() async {
    final gen = ++_genCarga;
    setState(() => _cargando = true);
    // P-GES-61: la pantalla carga por el CARGADOR ÚNICO
    // (cargarHorarioGymUnico): la caché pinta en cuanto está
    // (alTenerCache) y el resultado tipado trae cada fuente
    // por separado para juzgar el refresco.
    final r = await cargarHorarioGymUnico(
      alTenerCache: (diasCache) {
        if (!mounted || gen != _genCarga || _hayCambios) return;
        setState(() {
          _dias = diasCache;
          _firmaCargada = _firmaActual;
          _cargando = false;
        });
      },
    );
    // 1.50 (A9d-17): si un guardado se completó durante el
    // vuelo, esta foto ya nació vieja: se descarta entera.
    if (!mounted || gen != _genCarga) return;
    final delServidor = r.diasServidor;
    if (delServidor != null) {
      final firmaServidor =
          jsonEncode(delServidor.map((d) => d.toJson()).toList());
      if (!_hayCambios) {
        // Sin ediciones en curso: la foto del servidor
        // manda y la caché se actualiza con ella.
        setState(() {
          _dias = delServidor;
          _firmaCargada = _firmaActual;
          _cargando = false;
          _refrescoFallo = false;
          _conflictoServidor = null;
        });
        try {
          await _escribirCache(delServidor);
        } catch (_) {}
      } else if (firmaServidor != _firmaCargada) {
        // P-GES-61: CONFLICTO — el servidor trae otra
        // versión y el dueño está editando la suya. Se
        // DECLARA (banner en build) y NO se sobrescribe
        // nada: ni la copia en pantalla ni la caché. Antes
        // (136-787) el refresco se descartaba en silencio y
        // el dueño guardaba encima sin saber que había
        // otra versión.
        setState(() {
          _cargando = false;
          _refrescoFallo = false;
          _conflictoServidor = delServidor;
        });
      } else {
        // El servidor confirma la misma base que se cargó:
        // las ediciones del dueño van sobre ella, sin
        // conflicto que declarar.
        setState(() {
          _cargando = false;
          _refrescoFallo = false;
        });
      }
      return;
    }
    // Sin foto del servidor: manda la caché (si la hay).
    if (_dias.isNotEmpty) {
      // 1.36 H-B3 (136-789): con copia en pantalla, el
      // fallo del refresco se anuncia con el chip «Sin
      // conexión: copia guardada», no en silencio.
      setState(() {
        _cargando = false;
        _refrescoFallo = r.refrescoFallo;
      });
    } else {
      setState(() => _cargando = false);
      mostrarSnack(context,
          'No se pudo cargar el horario: sin conexión y sin '
          'una copia guardada en este teléfono.',
          significado: SignificadoChip.error);
    }
  }

  /// P-GES-61: el dueño elige la versión del servidor en el
  /// conflicto declarado: sus ediciones se descartan A SU
  /// ORDEN (nunca por el refresco) y la caché se actualiza.
  Future<void> _usarVersionServidor() async {
    final delServidor = _conflictoServidor;
    if (delServidor == null) return;
    // 20×20 T3 · S10 m035-02: usar la del servidor
    // DESCARTA la edición en curso — con cambios sin
    // guardar, primero se CONFIRMA el descarte (antes
    // era un toque y el trabajo se perdía en silencio).
    if (_hayCambios) {
      final descarta = await DialogoApp.confirmar(
        context,
        titulo: 'Descartar tus cambios',
        mensaje: 'Estás editando el horario y aún no has '
            'guardado. Si usas la versión del servidor, '
            'tus cambios se pierden.',
        aceptar: 'Descartar y usar la del servidor',
        cancelar: 'Seguir editando',
        icono: Icons.warning_amber_rounded,
        peligro: true,
      );
      if (!descarta || !mounted) return;
    }
    setState(() {
      _dias = delServidor;
      _firmaCargada = _firmaActual;
      _conflictoServidor = null;
      _conflictoResueltoLocal = false;
      _errorGuardado = null;
      _diaConError = null;
    });
    aplicarHorarioAFranjas(_dias);
    try {
      await _escribirCache(delServidor);
    } catch (_) {}
  }

  /// 1.25 T119 (F3-12): validación local de rangos antes de
  /// guardar — antes un rango invertido o solapado viajaba al
  /// servidor y volvía como error crudo. Devuelve el problema
  /// en lenguaje llano o null si todo está bien.
  /// 1.36 H-B3 (136-784): devuelve también el día implicado
  /// para señalarlo inline y llevar el scroll hasta él.
  ({String mensaje, int diaSemana})? _validarRangos() {
    // P-GES-61: por el parser HH:MM único.
    int? min(String? hhmm) => minutosDeHhMm(hhmm);

    for (final d in _dias) {
      if (!d.abierto) continue;
      final a1 = min(d.apertura1), c1 = min(d.cierre1);
      if (a1 == null || c1 == null) {
        return (
          mensaje:
              '${d.nombre}: falta la hora de apertura o de cierre del Turno 1.',
          diaSemana: d.diaSemana
        );
      }
      if (a1 >= c1) {
        return (
          mensaje:
              '${d.nombre}: la apertura del Turno 1 debe ser antes que su cierre.',
          diaSemana: d.diaSemana
        );
      }
      final hay2 = d.apertura2 != null || d.cierre2 != null;
      if (hay2) {
        final a2 = min(d.apertura2), c2 = min(d.cierre2);
        if (a2 == null || c2 == null) {
          return (
            mensaje: '${d.nombre}: el Turno 2 necesita apertura y cierre.',
            diaSemana: d.diaSemana
          );
        }
        if (a2 >= c2) {
          return (
            mensaje:
                '${d.nombre}: la apertura del Turno 2 debe ser antes que su cierre.',
            diaSemana: d.diaSemana
          );
        }
        if (a2 < c1) {
          return (
            mensaje: '${d.nombre}: el Turno 2 se solapa con el Turno 1.',
            diaSemana: d.diaSemana
          );
        }
      }
    }
    return null;
  }

  /// 1.36 H-B3 (136-784): lleva el scroll hasta la tarjeta
  /// del día implicado en el error (tras el repintado que
  /// lo resalta).
  void _irAlDiaConError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _diaConError == null
          ? null
          : _clavesDia[_diaConError]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: AppMovimiento.media,
            curve: AppMovimiento.curva,
            alignment: 0.1);
      }
    });
  }

  // 1.50 (A9d-28): guarda SÍNCRONA de reentrada del
  // guardado (la de _guardando es de pintado y llega con
  // el setState): un segundo toque no duplica la RPC.
  bool _guardandoSync = false;

  Future<void> _guardar() async {
    if (_guardandoSync) return;
    _guardandoSync = true;
    try {
      await _guardarInterno();
    } finally {
      _guardandoSync = false;
    }
  }

  Future<void> _guardarInterno() async {
    if (!AuthService().isOwner) return;
    // 1.39 G8-07 (consolidado nº48): con la lista vacía o
    // incompleta (carga fallida sin caché) NO se envía nada:
    // el payload vacío borraba el horario del gym en el
    // servidor y sobrescribía la caché con [].
    if (_dias.length != 7) {
      // F2B-15: el error se dice UNA vez (la tarjeta inline),
      // no tarjeta + snack con el mismo texto.
      setState(() => _errorGuardado =
          'El horario no está cargado completo (7 días); '
          'no se guardó nada. Reintenta la carga.');
      return;
    }
    // F3-12: validar en local antes de molestar al servidor.
    final problema = _validarRangos();
    if (problema != null) {
      // 1.36 H-B3 (136-784): error INLINE sobre la lista y
      // scroll al día implicado (el snack solo, se iba y
      // el día culpable quedaba sin señalar).
      setState(() {
        _errorGuardado = problema.mensaje;
        _diaConError = problema.diaSemana;
      });
      // F2B-15: sin snack duplicado — la tarjeta inline manda.
      _irAlDiaConError();
      return;
    }
    setState(() {
      _errorGuardado = null;
      _diaConError = null;
    });
    // P-GES-61: con un conflicto del servidor aún sin
    // resolver, guardar sobrescribe aquella versión: se
    // DECLARA antes de la RPC y el dueño decide. Si lo
    // resuelve aquí a favor suyo, el conflicto queda
    // cerrado (declarado y aceptado, no silenciado).
    if (_conflictoServidor != null) {
      final seguir = await DialogoApp.confirmar(
        context,
        titulo: 'Hay otra versión en el servidor',
        mensaje: 'Mientras editabas llegó otra versión del '
            'horario del gym. Si guardas, la tuya la '
            'sobrescribe.',
        aceptar: 'Guardar la mía',
        icono: Icons.warning_amber_rounded,
        peligro: true,
      );
      if (!seguir || !mounted) return;
      setState(() => _conflictoServidor = null);
    }
    setState(() => _guardando = true);
    // P-GES-61: FASE 1 — la RPC, separada de la caché. Si
    // la RPC falla, no se guardó nada y el error es este.
    final payload = _dias.map((d) => d.toJson()).toList();
    try {
      await Supabase.instance.client
          .rpc('guardar_horarios', params: {
            'p_horarios': payload,
          })
          // 1.24 Bloque 4: timeout de escritura (12 s).
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      // SL-X2 (G12-8): mensaje amable + bitácora.
      AppLog.error('ui', 'horario_gym_guardar', d: '$e');
      if (mounted) {
        // 1.36 H-B3 (136-784): también inline.
        setState(() => _errorGuardado =
            'No se pudo guardar el horario: ${mensajeErrorAmable(e)}');
        mostrarSnack(context,
            'No se pudo guardar el horario: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
      if (mounted) setState(() => _guardando = false);
      return;
    }
    _firmaCargada = _firmaActual;
    // m037b-02: el guardado consume la elección «seguir
    // con la mía» — la banda de aviso se apaga.
    _conflictoResueltoLocal = false;
    // 1.50 (A9d-17): el guardado completado invalida toda
    // carga aún en vuelo (su foto es anterior a este dato).
    _genCarga++;
    // 1.25 T30: el horario recién guardado mueve las
    // franjas de turno al instante en este teléfono.
    aplicarHorarioAFranjas(_dias);
    // P-GES-61: FASE 2 — la caché local, en su propio paso:
    // el horario YA está guardado en el servidor; si la
    // copia de este teléfono falla, se dice como aviso (la
    // copia se rehace en la próxima carga), no como si el
    // guardado hubiera fracasado.
    var cacheFallo = false;
    try {
      await _escribirCache(_dias);
    } catch (e) {
      cacheFallo = true;
      AppLog.error('ui', 'horario_gym_guardar_cache', d: '$e');
    }
    if (mounted) {
      setState(() => _guardando = false);
      mostrarSnack(
          context,
          cacheFallo
              ? 'Horario guardado en el servidor; la copia de '
                  'este teléfono se actualizará al abrirlo de nuevo'
              : 'Horario guardado',
          significado: SignificadoChip.exito);
      // F3-12: mismo comportamiento que el editor hermano
      // (Entrenadores por turno): guardar y salir.
      Navigator.of(context).pop();
    }
  }

  Future<void> _editarHora(
      DiaHorario dia, String campo) async {
    final actual = campo == 'apertura1'
        ? dia.apertura1
        : campo == 'cierre1'
            ? dia.cierre1
            : campo == 'apertura2'
                ? dia.apertura2
                : dia.cierre2;
    TimeOfDay? inicial;
    // P-GES-61: la hora actual se lee con el parser único.
    final minActual = minutosDeHhMm(actual);
    if (minActual != null) {
      inicial =
          TimeOfDay(hour: minActual ~/ 60, minute: minActual % 60);
    }
    final picked = await showTimePicker(
      context: context,
      initialTime: inicial ?? const TimeOfDay(hour: 6, minute: 0),
    );
    if (picked != null && mounted) {
      final hh = picked.hour.toString().padLeft(2, '0');
      final mm =
          picked.minute.toString().padLeft(2, '0');
      setState(() {
        // 1.36 H-B3 (136-784): al corregir, el error y el
        // resaltado del día se retiran.
        _errorGuardado = null;
        _diaConError = null;
        final valor = '$hh:$mm';
        switch (campo) {
          case 'apertura1':
            dia.apertura1 = valor;
            break;
          case 'cierre1':
            dia.cierre1 = valor;
            break;
          case 'apertura2':
            dia.apertura2 = valor;
            break;
          case 'cierre2':
            dia.cierre2 = valor;
            break;
        }
      });
    }
  }

  /// 1.39 (GC-10): las franjas de un día en texto llano,
  /// para la vista de solo lectura del no-dueño.
  String _franjasDe(DiaHorario dia) {
    if (!dia.abierto) return 'Cerrado';
    final partes = <String>[];
    if (dia.apertura1 != null && dia.cierre1 != null) {
      partes.add('${dia.apertura1}–${dia.cierre1}');
    }
    if (dia.apertura2 != null && dia.cierre2 != null) {
      partes.add('${dia.apertura2}–${dia.cierre2}');
    }
    // P-GES-61: abierto sin franja completa = horario
    // incompleto, nunca «Cerrado».
    return partes.isEmpty
        ? 'Abierto · horario incompleto'
        : partes.join(' y ');
  }

  /// 1.39 (GC-10): el no-dueño VE el horario (la puerta de
  /// Ajustes promete «solo lectura»), con la tarjeta de la
  /// casa — antes era un texto pelado que ni enseñaba el
  /// horario. Sin controles: editar sigue siendo del dueño.
  Widget _vistaSoloLectura(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      children: [
        Tarjeta(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.schedule_rounded,
                      color: AppColores.textoSecundario(context)),
                  const SizedBox(width: AppEspacio.sm),
                  const Expanded(
                      child: Text('Horario del gym',
                          style: AppTexto.titulo)),
                ],
              ),
              if (textoHorarioCanonico(_dias).isNotEmpty) ...[
                const SizedBox(height: AppEspacio.sm),
                Text(textoHorarioCanonico(_dias),
                    style: AppTexto.secundario),
              ],
              const SizedBox(height: AppEspacio.sm),
              Text('Solo lectura: lo edita el dueño.',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.textoSecundario(context))),
              if (_refrescoFallo) ...[
                const SizedBox(height: AppEspacio.sm),
                const ChipEstado.semantico(
                    texto: 'Sin conexión: copia guardada',
                    significado: SignificadoChip.alerta),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.md),
        for (final dia in _dias)
          Padding(
            padding: const EdgeInsets.only(bottom: AppEspacio.md),
            child: Tarjeta(
              child: Row(
                children: [
                  Expanded(
                      child: Text(dia.nombre, style: AppTexto.cuerpo)),
                  Flexible(
                    child: Text(_franjasDe(dia),
                        textAlign: TextAlign.right,
                        style: AppTexto.secundario.copyWith(
                            color: dia.abierto
                                ? null
                                : AppColores.errorTexto(context),
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService().isOwner) {
      return Scaffold(
        appBar: appBarIron( 'Horario'),
        body: _cargando && _dias.isEmpty
            ? const EstadoCargando(texto: 'Cargando horario…')
            : _dias.isEmpty
                ? EstadoVacio(
                    icono: Icons.schedule_rounded,
                    titulo: 'No se pudo cargar el horario',
                    subtitulo:
                        'Sin conexión y sin una copia guardada en este teléfono.',
                    textoAccion: 'Reintentar',
                    onAccion: _cargar,
                  )
                : _vistaSoloLectura(context),
      );
    }
    // 1.25 T89: salir con cambios sin guardar pide
    // confirmación (mismo patrón que el editor del
    // patrón semanal, F3-11).
    // 1.50 (A9d-28): con un guardado EN CURSO no se sale:
    // canPop lo frena y el diálogo de «sin guardar» ni se
    // ofrece (la foto ya viaja al servidor).
    return PopScope(
      canPop: !_guardando && !_hayCambios,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _guardando) return;
        final salir = await DialogoApp.confirmar(
          context,
          titulo: 'Cambios sin guardar',
          mensaje:
              'Tienes cambios en el horario del gym que aún no se han guardado.',
          aceptar: 'Salir sin guardar',
          cancelar: 'Seguir editando',
          icono: Icons.warning_amber_rounded,
          peligro: true,
        );
        if (salir && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      appBar: appBarIron(
        'Horario del Gym',
      ),
      // P-GES-61: Guardar vive en la BARRA INFERIOR y SOLO
      // con cambios (y con la semana completa cargada —
      // 1.39 G8-07: con la carga fallida no se ofrece
      // guardar una lista vacía). Antes vivía en la barra
      // superior siempre visible, también sin nada que
      // guardar.
      bottomNavigationBar:
          (!_cargando && _dias.length == 7 && _hayCambios)
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppEspacio.lg,
                        AppEspacio.sm,
                        AppEspacio.lg,
                        AppEspacio.md),
                    child: FilledButton(
                      onPressed: _guardando ? null : _guardar,
                      child: _guardando
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2),
                            )
                          : const Text('Guardar horario'),
                    ),
                  ),
                )
              : null,
      body: _cargando
          ? const EstadoCargando(texto: 'Cargando horario…')
          // F3-12: sin caché y sin conexión el cuerpo quedaba
          // en blanco (lista de 0 días) sin decir nada.
          : _dias.isEmpty
              ? EstadoVacio(
                  icono: Icons.schedule_rounded,
                  titulo: 'No se pudo cargar el horario',
                  subtitulo:
                      'Sin conexión y sin una copia guardada en este teléfono.',
                  textoAccion: 'Reintentar',
                  onAccion: _cargar,
                )
              : Column(
              children: [
                // v1.6.0 (Jc): la entrada «Entrenadores por turno»
                // que vivía aquí se retiró — los turnos tienen UNA
                // sola puerta (el hub «Turnos» en Administración →
                // Clientes y equipo, y en Usuarios), con el plan
                // semanal, los ajustes por fecha y la precedencia.
                // Esta pantalla queda solo para el horario del gym.
                // 1.36 H-B3 (136-789): el resumen canónico
                // (textoHorarioCanonico) se calculaba y no
                // se pintaba en ninguna parte — ahora abre
                // la pantalla; y si el refresco falló, el
                // chip «Sin conexión: copia guardada».
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                      AppEspacio.md, AppEspacio.lg, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (textoHorarioCanonico(_dias).isNotEmpty)
                        Text(textoHorarioCanonico(_dias),
                            style: AppTexto.secundario),
                      if (_refrescoFallo) ...[
                        const SizedBox(height: AppEspacio.sm),
                        const ChipEstado.semantico(
                            texto: 'Sin conexión: copia guardada',
                            significado: SignificadoChip.alerta),
                      ],
                      // P-GES-61: el conflicto con la
                      // versión del servidor, DECLARADO
                      // antes de sobrescribir nada: la
                      // copia del dueño sigue intacta y él
                      // elige cuál manda.
                      if (_conflictoServidor != null) ...[
                        const SizedBox(height: AppEspacio.sm),
                        Tarjeta(
                          color:
                              AppColores.alerta.withValues(alpha: 0.12),
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.warning_amber_rounded,
                                      color: AppColores.alertaTexto(
                                          context)),
                                  const SizedBox(
                                      width: AppEspacio.sm),
                                  const Expanded(
                                    child: Text(
                                      'El horario cambió en el '
                                      'servidor mientras editabas. '
                                      'Tu copia no se ha tocado.',
                                      style: AppTexto.secundario,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppEspacio.sm),
                              Row(
                                children: [
                                  // m037b-02: las dos
                                  // acciones ya no son dos
                                  // TextButton iguales — la
                                  // que descarta la edición
                                  // va rellena y la de
                                  // seguir, de texto.
                                  FilledButton(
                                    onPressed: _usarVersionServidor,
                                    child: const Text(
                                        'Usar la del servidor'),
                                  ),
                                  TextButton(
                                    onPressed: () => setState(() {
                                      _conflictoServidor = null;
                                      _conflictoResueltoLocal =
                                          true;
                                    }),
                                    child: const Text(
                                        'Seguir con la mía'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                      // m037b-02: la elección «seguir con
                      // la mía» queda VISIBLE en una línea
                      // mientras se edita, hasta guardar.
                      if (_conflictoServidor == null &&
                          _conflictoResueltoLocal) ...[
                        const SizedBox(height: AppEspacio.sm),
                        Row(
                          children: [
                            Icon(Icons.warning_amber_rounded,
                                size: 16,
                                color: AppColores.alertaTexto(
                                    context)),
                            const SizedBox(width: AppEspacio.xs),
                            const Expanded(
                              child: Text(
                                'Estás editando tu versión: el '
                                'servidor tiene otra más '
                                'reciente y la tuya la '
                                'sobrescribirá al guardar.',
                                style: AppTexto.metadato,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_errorGuardado != null) ...[
                        const SizedBox(height: AppEspacio.sm),
                        Tarjeta(
                          color:
                              AppColores.error.withValues(alpha: 0.10),
                          child: Row(
                            children: [
                              Icon(Icons.error_outline_rounded,
                                  color:
                                      AppColores.errorTexto(context)),
                              const SizedBox(width: AppEspacio.sm),
                              Expanded(
                                child: Text(_errorGuardado!,
                                    style: AppTexto.secundario),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(AppEspacio.lg),
                    itemCount: _dias.length,
                    itemBuilder: (ctx, i) =>
                        _buildDiaCard(_dias[i]),
                  ),
                ),
              ],
            ),
      ),
    );
  }

  Widget _buildDiaCard(DiaHorario dia) {
    // F3-30: Tarjeta de la casa (antes Card de Material).
    // 1.36 H-B3 (136-784): la tarjeta lleva su GlobalKey
    // (para llevar el scroll al día del error) y se tiñe
    // si es el día implicado en el error de guardado.
    return Padding(
      key: _clavesDia.putIfAbsent(dia.diaSemana, () => GlobalKey()),
      padding:
          const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        color: _diaConError == dia.diaSemana
            ? AppColores.error.withValues(alpha: 0.08)
            : null,
        padding: const EdgeInsets.all(AppEspacio.lg),
        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    dia.nombre,
                    style: AppTexto.titulo,
                  ),
                ),
                // 1.36 H-B3 (136-789): el Switch se anuncia
                // («Abierto»/«Cerrado» de ese día) — antes
                // era un interruptor sin etiqueta semántica.
                Semantics(
                  label: '${dia.nombre}: abierto',
                  toggled: dia.abierto,
                  child: Switch(
                    value: dia.abierto,
                    onChanged: (v) {
                      setState(
                          () => dia.abierto = v);
                    },
                  ),
                ),
                Text(
                  dia.abierto
                      ? 'Abierto'
                      : 'Cerrado',
                  // 1.36 H-B3 (136-789): tokens de estado
                  // con contexto (fuera exitoOscuro /
                  // errorOscuro fijos, ilegibles en oscuro).
                  style: AppTexto.metadato.copyWith(color: dia.abierto
                        ? AppColores.exitoTexto(context)
                        : AppColores.errorTexto(context), fontWeight: FontWeight.w600),
                ),
              ],
            ),
            // 1.36 H-B3 (136-788): aviso de lo que NO mueve
            // turnos — domingo sin franjas y sábado sin
            // tarde, aunque el gym abra.
            if (dia.diaSemana == 7)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                  'El domingo no hay turnos: este horario no crea franjas de turno.',
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                ),
              ),
            if (dia.diaSemana == 6)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Text(
                  'La tarde del sábado no crea franja de turno.',
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context)),
                ),
              ),
            if (dia.abierto) ...[
              const Divider(),
              Text('Turno 1',
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
              Row(
                children: [
                  Expanded(
                    child: _horaChip(
                        'Apertura',
                        dia.apertura1,
                        () => _editarHora(
                            dia, 'apertura1')),
                  ),
                  const Padding(
                    padding:
                        EdgeInsets.symmetric(
                            horizontal: AppEspacio.sm),
                    child: Text('—'),
                  ),
                  Expanded(
                    child: _horaChip(
                        'Cierre',
                        dia.cierre1,
                        () => _editarHora(
                            dia, 'cierre1')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Turno 2 (opcional)',
                  style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
              Row(
                children: [
                  Expanded(
                    child: _horaChip(
                      'Apertura',
                      dia.apertura2,
                      () => _editarHora(
                          dia, 'apertura2'),
                      // SL-X2 (G12-10): SIN borrado por
                      // pulsación larga — era un gesto
                      // destructivo oculto y duplicado; la
                      // única vía de quitar el Turno 2 es el
                      // botón visible «Quitar turno 2».
                    ),
                  ),
                  const Padding(
                    padding:
                        EdgeInsets.symmetric(
                            horizontal: AppEspacio.sm),
                    child: Text('—'),
                  ),
                  Expanded(
                    child: _horaChip(
                      'Cierre',
                      dia.cierre2,
                      () => _editarHora(
                          dia, 'cierre2'),
                      // SL-X2 (G12-10): SIN borrado por
                      // pulsación larga (aquí ni snack
                      // había); queda solo el botón visible.
                    ),
                  ),
                ],
              ),
              // F3-12: borrar el Turno 2 con un botón visible
              // (antes solo existía por presión larga, sin
              // ninguna pista en pantalla).
              if (dia.apertura2 != null || dia.cierre2 != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.delete_outline_rounded,
                        size: 18),
                    label: const Text('Quitar turno 2'),
                    onPressed: () {
                      // 20×20 T3 · m038-03: quitar el turno
                      // 2 sale con Deshacer en el aviso —
                      // antes ambas horas se anulaban al
                      // instante sin vuelta atrás en la
                      // propia edición.
                      final apertura2Previa = dia.apertura2;
                      final cierre2Previo = dia.cierre2;
                      setState(() {
                        dia.apertura2 = null;
                        dia.cierre2 = null;
                        // F2B-15: si el error era del Turno 2,
                        // se retira al quitar su causa.
                        if (_diaConError == dia.diaSemana) {
                          _errorGuardado = null;
                          _diaConError = null;
                        }
                      });
                      // F2B-15: nada de «eliminado» antes de
                      // guardar — es un cambio pendiente.
                      mostrarSnackControladoEnMessenger(
                        ScaffoldMessenger.of(context),
                        'Turno 2 quitado de ${dia.nombre}: '
                        'pulsa «Guardar horario» para aplicarlo.',
                        accion: 'Deshacer',
                        alAccion: () {
                          if (!mounted) return;
                          setState(() {
                            dia.apertura2 = apertura2Previa;
                            dia.cierre2 = cierre2Previo;
                          });
                        },
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  // 1.49 (A9d-12): _horaChip ya no acepta onLongPress:
  // ningún llamador lo pasaba (verificados los 4 sitios);
  // era código muerto conectado.
  Widget _horaChip(
      String label, String? valor, VoidCallback onTap) {
    // 1.36 H-B3 (136-789): el chip se anuncia como botón
    // con su hora («Apertura: 06:00») y el InkWell recorta
    // la onda con el mismo radio del borde (antes la onda
    // salía cuadrada sobre la caja redondeada).
    return Semantics(
      button: true,
      label: '$label: ${valor ?? 'sin hora'}',
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadio.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(
            vertical: 10, horizontal: AppEspacio.md),
        decoration: BoxDecoration(
          border: Border.all(
              color: AppColores.borde(context)),
          borderRadius:
              BorderRadius.circular(AppRadio.sm),
        ),
        child: Column(
          children: [
            Text(label,
                style: AppTexto.minuscula.copyWith(color: AppColores.textoSecundario(context))),
            Text(
              valor ?? '--:--',
              style: AppTexto.titulo.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
