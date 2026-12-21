/// v1.3.6 (ítem 1A): bandeja "Avisos WhatsApp de Hoy".
///
/// Cumpleañeros, vencimientos, recordatorios y recibos de pago con botón
/// directo a wa.me (1 toque, sin entrar a la ficha).
///
/// v1.13.0 (Bloque 4, Argón ajuste 5): el progreso («contactado»)
/// vive en SQLite local (tabla avisos_wa_contactados: cliente_id +
/// tipo + fecha Habana), NO solo en RAM ni en SharedPreferences:
/// Android mata el proceso al ir a WhatsApp y el estado se perdía.
/// Las claves viejas de prefs se migran una sola vez al primer uso.
/// Además: barra de progreso real, filtro «solo con teléfono»,
/// búsqueda por nombre, subgrupos de atraso en Vencidos y modo
/// «Enviar en lote» (siguiente aviso sin teléfono no: solo con
/// teléfono, en orden de la bandeja).
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import 'dart:convert';

import '../negocio.dart';
import '../avisos_automaticos.dart';
import '../avisos_wa_modelo.dart';
import '../app_log.dart';
import '../auth.dart';
import '../localdb.dart';
import '../tiempo.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'dialogo_telefono.dart';
import 'diseno.dart';
import 'tarjetas_wa.dart';
import 'ficha.dart';
import 'widgets.dart';
import 'ventana_aviso.dart';

/// 1.25 Panel 13: el estado de un aviso dentro del lote —
/// el «resultado por partes» de la acción en lote. La
/// clave es la misma del registro de atendidos
/// (tipo + cliente_id).
String claveAvisoLote(Map<String, dynamic> a) =>
    '${a['tipo']}_${a['cliente_id']}';

enum EstadoAvisoLote { contactado, sinTelefono, pendiente }

EstadoAvisoLote estadoAvisoLote(
    Map<String, dynamic> a, Set<String> tocados) {
  if (tocados.contains(claveAvisoLote(a))) {
    return EstadoAvisoLote.contactado;
  }
  if (normalizarTelefonoWaMe('${a['telefono'] ?? ''}').isEmpty) {
    return EstadoAvisoLote.sinTelefono;
  }
  return EstadoAvisoLote.pendiente;
}

/// Los avisos agrupados por su estado en el lote (las tres
/// partes del resultado, en orden de lectura: hechos,
/// imposibles y restantes).
Map<EstadoAvisoLote, List<Map<String, dynamic>>> resumenLoteAvisos(
    List<Map<String, dynamic>> avisos, Set<String> tocados) {
  final grupos = <EstadoAvisoLote, List<Map<String, dynamic>>>{
    EstadoAvisoLote.contactado: [],
    EstadoAvisoLote.sinTelefono: [],
    EstadoAvisoLote.pendiente: [],
  };
  for (final a in avisos) {
    grupos[estadoAvisoLote(a, tocados)]!.add(a);
  }
  return grupos;
}

/// F3B-03 (1.48): el orden de trabajo de la pasada (el
/// mismo del lote): Vencidos > Vencen hoy > Por vencer >
/// Recibos > Cumpleaños; un tipo desconocido va al final.
const ordenTiposPasadaGuiada = [
  'vencido',
  'vence_hoy',
  'por_vencer',
  'recibo',
  'cumple',
];

/// F3B-03 (PURO): los avisos en el orden de la pasada
/// guiada, sin tocar la lista de entrada.
List<Map<String, dynamic>> ordenarAvisosPasada(
    List<Map<String, dynamic>> avisos) {
  final copia = [...avisos];
  copia.sort((a, b) {
    var ia = ordenTiposPasadaGuiada.indexOf('${a['tipo']}');
    var ib = ordenTiposPasadaGuiada.indexOf('${b['tipo']}');
    if (ia < 0) ia = ordenTiposPasadaGuiada.length;
    if (ib < 0) ib = ordenTiposPasadaGuiada.length;
    return ia.compareTo(ib);
  });
  return copia;
}

/// Rótulo corto del tipo de aviso para el resumen.
String rotuloTipoAvisoLote(String tipo) => switch (tipo) {
      'vencido' => 'Vencido',
      'vence_hoy' => 'Vence hoy',
      'por_vencer' => 'Por vencer',
      'recibo' => 'Recibo',
      'cumple' => 'Cumpleaños',
      _ => tipo,
    };

/// 1.39 G3-04: ¿la tarjeta de aviso compartida marca el aviso
/// como atendido? Solo si la imagen se compartió de verdad Y
/// el usuario confirma el envío — el mismo patrón de
/// Cumpleaños (compartir tampoco prueba que se envió). Antes
/// el bool de compartir se descartaba y el aviso nunca se
/// marcaba: el mismo cliente podía recibirlo dos veces
/// (tarjeta + lote).
bool debeMarcarAtendidoTrasTarjeta({
  required bool compartio,
  required bool confirmado,
}) =>
    compartio && confirmado;

class BandejaWhatsappScreen extends StatefulWidget {
  /// 1.32 «Mostrador Táctico»: embebida = pestaña «Avisos
  /// WhatsApp» del Pilar 2 (sin su AppBar).
  final bool embebida;
  const BandejaWhatsappScreen({super.key, this.embebida = false});

  @override
  State<BandejaWhatsappScreen> createState() =>
      _BandejaWhatsappScreenState();
}

class _BandejaWhatsappScreenState extends State<BandejaWhatsappScreen>
    with WidgetsBindingObserver {
  bool _cargando = true;
  // 1.25 Panel 14: la carga falló — el vacío debe decirlo,
  // no «Sin avisos por hoy».
  bool _falloCarga = false;
  List<Map<String, dynamic>> _avisos = [];
  // 1.45 (variante B): la foto del registro de envíos
  // automáticos de hoy (null = el registro no respondió;
  // la bandeja manual funciona igual, sin franja de
  // problemas ni sección «Falló hoy»).
  RegistroEnviosHoy? _registro;
  // F1F-14: el registro no se pudo LEER (distinto de «día
  // sin envíos»): la franja lo dice y ningún envío del
  // sistema se da por pendiente manual por ese fallo.
  bool _registroNoLeido = false;
  // Claves SQLite 'tipo_clienteId' del día (tabla
  // avisos_wa_contactados). NUNCA solo en RAM.
  Set<String> _tocados = {};
  late String _hoy;
  // Corrección panel 1.13: el aviso que se abrió en WhatsApp y
  // espera confirmación al volver (sin marcar todavía).
  Map<String, dynamic>? _confirmarAlVolver;
  bool _confirmarEnLote = false;
  // v1.13.0: filtros de la bandeja.
  bool _soloConTelefono = false;
  // SL-10 G04-5: los controles nacen PLEGADOS tras su
  // botón resumen; la lista de avisos es la protagonista.
  bool _controlesAbiertos = false;
  String _busqueda = '';
  final _busquedaCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _hoy = hoyHabanaIso();
    _cargar();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _busquedaCtrl.dispose();
    super.dispose();
  }

  /// Corrección panel 1.13 (MEDIO): al volver de WhatsApp se
  /// pregunta si el mensaje se envió, en vez de marcar atendido
  /// al abrir wa.me. El temporizador del Deshacer corría
  /// mientras WhatsApp estaba en primer plano y ya había
  /// expirado al volver; y si no se enviaba nada, el aviso
  /// quedaba marcado igual. Sin confirmar, sigue pendiente
  /// (fallo seguro: no se pierde ningún aviso).
  /// P-GES-62: la confirmación pendiente PERSISTE en prefs:
  /// si Android mata la app con WhatsApp en primer plano,
  /// al reabrir la bandeja la pregunta se repone desde el
  /// disco en vez de perderse (y con ella la marca de
  /// atendido y el avance del lote).
  static const _claveConfirmacionPendiente =
      'wa_confirmar_pendiente_v1';

  Future<void> _guardarConfirmacionPendiente(
      Map<String, dynamic> a, bool enLote) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _claveConfirmacionPendiente,
          jsonEncode({'aviso': a, 'enLote': enLote}));
    } catch (_) {}
  }

  Future<void> _limpiarConfirmacionPendiente() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_claveConfirmacionPendiente);
    } catch (_) {}
  }

  Future<void> _restaurarConfirmacionPendiente() async {
    if (_confirmarAlVolver != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_claveConfirmacionPendiente);
      if (raw == null || raw.isEmpty) return;
      final datos = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final aviso =
          Map<String, dynamic>.from(datos['aviso'] as Map);
      _confirmarAlVolver = aviso;
      _confirmarEnLote = datos['enLote'] == true;
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _preguntarConfirmacion();
        });
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _preguntarConfirmacion();
  }

  Future<void> _preguntarConfirmacion() async {
    final a = _confirmarAlVolver;
    if (a == null || !mounted) return;
    _confirmarAlVolver = null;
    // A10-29·i (SOL): lo persistido NO se limpia al MOSTRAR
    // la pregunta — la promesa P-GES-62 es que si el proceso
    // muere con la pregunta en pantalla, se repone desde
    // prefs al reabrir. La limpieza va tras la RESPUESTA:
    // sin respuesta, la pregunta sobrevive.
    final enLote = _confirmarEnLote;
    // 20×20 T3 · S16-07: la pregunta gana la salida
    // NEGATIVA — el mismo diálogo de dos botones de la
    // tarjeta (_confirmarEnvioTarjeta): «No lo envié»
    // limpia lo persistido SIN marcar al cliente como
    // contactado. Antes solo existía «Sí, enviado» en un
    // snack y la pregunta resucitaba sin salida. Cerrar
    // el diálogo sin responder (null) NO cuenta como
    // respuesta: la pregunta se repone al reabrir.
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Se envió el aviso?'),
        content: Text('¿Enviaste el mensaje a '
            '${a['nombre'] ?? 'este cliente'} por WhatsApp?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No lo envié')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Sí, enviado')),
        ],
      ),
    );
    if (r == null) {
      // Sin respuesta: la pregunta vuelve a quedar
      // pendiente (se repondrá desde prefs al reabrir).
      _confirmarAlVolver = a;
      _confirmarEnLote = enLote;
      return;
    }
    // Respondida: ya sí se limpia lo persistido.
    unawaited(_limpiarConfirmacionPendiente());
    if (!r) {
      if (mounted) {
        mostrarSnack(
          context,
          'Sin marcar: el aviso sigue pendiente.',
          significado: SignificadoChip.alerta,
        );
      }
      return;
    }
    await _setAtendido(a, true);
    if (!mounted) return;
    if (enLote) {
      final quedan = _pendientesLote();
      mostrarSnack(
        context,
        quedan > 0
            ? 'Contactado. Quedan $quedan en el lote.'
            : 'Lote completo.',
        // Panel 13: al cerrar el lote, el snack lleva
        // al resultado por partes (qué se hizo, qué
        // no se pudo y qué falta).
        accion: quedan > 0 ? 'Siguiente' : 'Ver resumen',
        alAccion: quedan > 0 ? _enviarLote : _mostrarResumenLote,
      );
    } else {
      mostrarSnack(
        context,
        'Marcado como contactado.',
        accion: 'Deshacer',
        alAccion: () => _setAtendido(a, false),
      );
    }
  }

  /// Clave de "Atendido" en SQLite: tipo + cliente_id (la fecha va
  /// en su propia columna). La categoría evita que alguien atendido
  /// hoy en "Por vencer" aparezca atenuado mañana en "Vencen hoy".
  String _clave(Map<String, dynamic> a) => claveAvisoLote(a);

  /// 1.45 (variante B): ¿el sistema ya envió SOLO el
  /// aviso automático de este cliente hoy? El registro
  /// habla en su vocabulario (vencimiento/comprobante/
  /// regalo_cumpleanos); la bandeja, en el suyo
  /// (vencido/vence_hoy/por_vencer/recibo/cumple): el
  /// puente es el tipo normalizado de cada lado.
  /// A10-15·i: el tipo de la bandeja en el vocabulario
  /// del registro del sistema, en un solo sitio (antes el
  /// switch vivía copiado en _enviadoSistema y _horaSistema).
  String? _tipoSistemaDe(Map<String, dynamic> a) {
    return switch ('${a['tipo']}') {
      'vencido' || 'vence_hoy' || 'por_vencer' => 'vencimiento',
      'recibo' => 'recibo',
      'cumple' => 'cumple',
      _ => null,
    };
  }

  bool _enviadoSistema(Map<String, dynamic> a) {
    final reg = _registro;
    if (reg == null) return false;
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    if (cid <= 0) return false;
    final t = _tipoSistemaDe(a);
    if (t == null) return false;
    return reg.clavesEnviadasSistema.contains('$t:$cid');
  }

  /// La hora a la que el sistema envió el aviso (para el
  /// «Enviado por el sistema · 8:56» de la fila).
  DateTime? _horaSistema(Map<String, dynamic> a) {
    final reg = _registro;
    if (reg == null) return null;
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    if (cid <= 0) return null;
    final t = _tipoSistemaDe(a);
    if (t == null) return null;
    return reg.horaEnvioSistema(t, cid);
  }

  /// «8:56» / «7:02 p. m.» en hora local del teléfono.
  static String _horaCorta(DateTime f) {
    final l = f.toLocal();
    final h12 = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final mm = l.minute.toString().padLeft(2, '0');
    return '$h12:$mm ${l.hour < 12 ? 'a. m.' : 'p. m.'}';
  }

  /// Migración única desde SharedPreferences (1.3.8/1.3.6): las
  /// claves atendido_YYYY-MM-DD_* de HOY pasan a SQLite y se borran
  /// de prefs; las de días viejos solo se borran. Después de esto,
  /// prefs ya no se usa para el progreso de la bandeja.
  ///
  /// Corrección panel 1.13 (MEDIO): el tipo puede llevar guion
  /// bajo (vence_hoy, por_vencer). El parseo viejo tomaba solo
  /// el primer segmento como tipo y el resto como id, así que
  /// el id salía «hoy_123», el parse fallaba y la clave se
  /// borraba igual: el progreso se perdía. Ahora el id es el
  /// ÚLTIMO segmento y el tipo es todo lo del medio; y una
  /// clave de hoy con valor true que no parsea NO se borra,
  /// para no perderla en un reintento futuro.
  /// A10-06·i: la migración legacy corre UNA vez por
  /// proceso; el flag solo se marca si el bucle termina
  /// sin excepción (si falla, la próxima carga reintenta).
  static bool _migracionPrefsHecha = false;

  Future<void> _migrarDesdePrefs() async {
    if (_migracionPrefsHecha) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys().toList()) {
        String? prefijo;
        if (k.startsWith('wa_tocado_')) {
          prefijo = 'wa_tocado_';
        } else if (k.startsWith('atendido_')) {
          prefijo = 'atendido_';
        } else {
          continue;
        }
        final resto = k.substring(prefijo.length);
        final partes = resto.split('_');
        if (partes.length < 3) {
          await prefs.remove(k);
          continue;
        }
        final fecha = partes[0];
        if (fecha != _hoy || prefs.getBool(k) != true) {
          await prefs.remove(k);
          continue;
        }
        final cid = int.tryParse(partes.last);
        if (cid == null) continue; // No borrar: reintento futuro.
        final tipo = partes.sublist(1, partes.length - 1).join('_');
        await LocalDb.instance.marcarAvisoWaContactado(cid, tipo, _hoy);
        await prefs.remove(k);
      }
      _migracionPrefsHecha = true;
    } catch (_) {}
  }

  Future<void> _cargar() async {
    // A10-27·i (SOL): _cargar también se invoca desde
    // futuros que completan tarde (p. ej. el .then tras
    // compartir): con el State ya desmontado, el setState
    // de entrada lanzaba. Sin montado no hay carga.
    if (!mounted) return;
    // Argón #10-4: _hoy se fijaba solo en initState. Si la app
    // quedaba abierta de un día para otro y se refrescaba, los
    // avisos eran del día nuevo pero las marcas de contactado se
    // guardaban bajo la fecha vieja. Se refresca en cada carga.
    _hoy = hoyHabanaIso();
    setState(() => _cargando = true);
    // v1.3.6 (auditoría Argón, Fix 1a): la bandeja es solo del dueño.
    // Guard en la pantalla además del botón oculto en Home.
    if (!AuthService().isOwner) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    try {
      // A10-05·i: avisos y registro son lecturas
      // independientes — el registro arranca ANTES de
      // esperar los avisos y se recoge después.
      final futuroRegistro = leerRegistroEnviosHoyTriestado();
      final avisos = await avisosWhatsappHoy();
      // 1.45 (variante B): el registro de envíos
      // automáticos se lee en paralelo a la carga local;
      // su fuente nunca lanza (null si no respondió) y
      // su fallo jamás marca _falloCarga: la bandeja
      // manual no depende de él.
      final lecturaRegistro = await futuroRegistro;
      final registro = lecturaRegistro.ok ? lecturaRegistro.registro : null;
      final registroNoLeido = !lecturaRegistro.ok;
      await _migrarDesdePrefs();
      final tocados =
          await LocalDb.instance.avisosWaContactados(_hoy);
      // 1.36 (136-231): para los avisos de VENCIMIENTO manda el
      // registro único — un cliente ya avisado de ESTE
      // vencimiento (ayer, desde Listas o desde aquí) sale
      // atendido también hoy: las dos superficies afirman el
      // mismo hecho y nadie recibe dos avisos por el mismo
      // vencimiento. El «contactado hoy» de la tabla sigue
      // rigiendo los tipos del día (cumple, recibo).
      final vigentes =
          await LocalDb.instance.idsAvisadosVigentes();
      for (final a in avisos) {
        if (!LocalDb.tiposAvisoVencimiento.contains('${a['tipo']}')) {
          continue;
        }
        final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
        if (cid > 0 && vigentes.contains(cid)) {
          tocados.add(_clave(a));
        }
      }
      // 1.25 T42: la marca de la pantalla de Cumpleaños (prefs
      // felicitado_<año>_<id>) también apaga el aviso aquí:
      // las dos pantallas comparten marca o el cliente recibe
      // dos felicitaciones el mismo día.
      try {
        final prefs = await SharedPreferences.getInstance();
        final anio = ahoraHabana().year;
        for (final a in avisos) {
          if ('${a['tipo']}' != 'cumple') continue;
          final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
          if (cid > 0 &&
              prefs.getBool('felicitado_${anio}_$cid') == true) {
            tocados.add(_clave(a));
          }
        }
      } catch (_) {}
      if (mounted) {
        setState(() {
          _avisos = avisos;
          _tocados = tocados;
          _registro = registro;
          _registroNoLeido = registroNoLeido;
          _cargando = false;
          _falloCarga = false;
          // A10-01·i: entradas nuevas ⇒ derivados nuevos.
          _invalidarDerivadosWa();
        });
        // P-GES-62: reponer la confirmación de envío que
        // hubiera quedado pendiente de una sesión muerta.
        unawaited(_restaurarConfirmacionPendiente());
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  /// 1.49 (A10-01·i): caché de la clasificación y del
  /// filtrado. Antes, CADA acceso a `_clasificados`
  /// reclasificaba todos los avisos y `_clasificadoDe`
  /// barría la lista por aviso (trabajo cuadrático en
  /// cada rebuild, y teclear en la búsqueda dispara un
  /// rebuild por tecla). La caché se invalida en los
  /// únicos sitios que mutan sus entradas: `_cargar`
  /// (avisos/tocados/registro nuevos), el pintado
  /// optimista de `_setAtendido` (tocados) y los cambios
  /// de filtro/búsqueda. Con las mismas entradas, la
  /// clasificación y el filtrado son los mismos.
  List<AvisoClasificado>? _clasificadosCache;
  Map<Map<String, dynamic>, AvisoClasificado>? _clasificadoPorAviso;
  List<Map<String, dynamic>>? _filtradosCache;

  void _invalidarDerivadosWa() {
    _clasificadosCache = null;
    _clasificadoPorAviso = null;
    _filtradosCache = null;
  }

  /// P-GES-62: la clasificación ÚNICA de los avisos de hoy
  /// (avisos_wa_modelo.dart): franja, secciones, progreso y
  /// lote derivan de estos estados excluyentes, no cada uno
  /// por su cuenta. Los fallos activos salen del registro
  /// por clave tipo+cliente.
  List<AvisoClasificado> get _clasificados {
    final cache = _clasificadosCache;
    if (cache != null) return cache;
    final lista = clasificarAvisosWa(
      _avisos,
      tocados: _tocados,
      enviadosSistema: _registro?.clavesEnviadasSistema ?? const {},
      fallosSistema: {
        for (final e in _registro?.fallosHoy ?? const <EnvioAutomatico>[])
          if (e.tipoBandeja != null && e.clienteId != null)
            '${e.tipoBandeja}:${e.clienteId}',
      },
      tieneTelefono: (a) =>
          normalizarTelefonoWaMe('${a['telefono'] ?? ''}').isNotEmpty,
    );
    _clasificadosCache = lista;
    // Lookup O(1) por identidad del aviso (las claves de
    // un Map en Dart comparan por identidad cuando el tipo
    // no redefine ==, como estos Map de fila): equivale al
    // barrido con `identical` de antes.
    _clasificadoPorAviso = {for (final c in lista) c.aviso: c};
    return lista;
  }

  AvisoClasificado? _clasificadoDe(Map<String, dynamic> a) {
    _clasificados; // asegura la caché construida
    return _clasificadoPorAviso?[a];
  }

  /// Avisos tras aplicar los filtros (teléfono + búsqueda).
  /// P-GES-62: la búsqueda compara SIN acentos («jose»
  /// encuentra a «José»).
  List<Map<String, dynamic>> get _avisosFiltrados {
    final cache = _filtradosCache;
    if (cache != null) return cache;
    final lista = _avisos.where((a) {
      if (_soloConTelefono &&
          normalizarTelefonoWaMe('${a['telefono'] ?? ''}').isEmpty) {
        return false;
      }
      if (_busqueda.isNotEmpty &&
          !nombreCoincideBusquedaWa('${a['nombre'] ?? ''}', _busqueda)) {
        return false;
      }
      return true;
    }).toList();
    _filtradosCache = lista;
    return lista;
  }

  /// 1.50 (A10-11·i): predicado CANÓNICO del lote = el del
  /// envío real (_siguienteLote). Contador y pasada guiada
  /// pasan por ESTE MISMO predicado: lo que se cuenta y lo
  /// que se recorre es exactamente lo que se va a enviar.
  bool _esPendienteLote(Map<String, dynamic> a) {
    if (_tocados.contains(_clave(a))) return false;
    // 1.45 (variante B): lo que el sistema ya envió
    // solo no se reenvía en el lote manual.
    if (_enviadoSistema(a)) return false;
    return normalizarTelefonoWaMe('${a['telefono'] ?? ''}')
        .isNotEmpty;
  }

  List<Map<String, dynamic>> _pendientesDeLote() =>
      _avisosFiltrados.where(_esPendienteLote).toList();

  /// Próximo aviso del lote: sin contactar y CON teléfono, en el
  /// orden de la bandeja (Vencidos > Vencen hoy > Por vencer >
  /// Recibos > Cumpleaños).
  Map<String, dynamic>? _siguienteLote() {
    const orden = [
      'vencido',
      'vence_hoy',
      'por_vencer',
      'recibo',
      'cumple'
    ];
    final pendientes = _pendientesDeLote();
    pendientes.sort((a, b) {
      final ia = orden.indexOf('${a['tipo']}');
      final ib = orden.indexOf('${b['tipo']}');
      return ia.compareTo(ib);
    });
    return pendientes.isEmpty ? null : pendientes.first;
  }

  int _pendientesLote() => _pendientesDeLote().length;

  /// 1.25 Panel 13: el resultado POR PARTES del lote —
  /// quién quedó contactado, quién no se pudo (sin
  /// teléfono) y quién falta, con nombres. Sin esto, el
  /// lote solo decía «completo» y el detalle se perdía.
  void _mostrarResumenLote() {
    // 1.39 (G-A-53): el resumen del lote se compone sobre
    // la lista FILTRADA — es la que el lote trabaja. Sin
    // filtro activo, filtrada y completa coinciden.
    final grupos = resumenLoteAvisos(_avisosFiltrados, _tocados);
    Widget seccion(String titulo, IconData icono,
        List<Map<String, dynamic>> filas) {
      if (filas.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppEspacio.md),
          Row(children: [
            Icon(icono, size: 18, color: AppColores.naranja),
            const SizedBox(width: 6),
            Text('$titulo (${filas.length})',
                style: AppTexto.etiqueta),
          ]),
          const SizedBox(height: 4),
          for (final a in filas)
            Padding(
              padding: const EdgeInsets.only(left: AppEspacio.xl, bottom: 2),
              child: Text(
                  '${a['nombre'] ?? 'Sin nombre'} · '
                  '${rotuloTipoAvisoLote('${a['tipo'] ?? ''}')}',
                  style: AppTexto.secundario),
            ),
        ],
      );
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Resultado del lote'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              seccion('Contactados', Icons.check_circle_rounded,
                  grupos[EstadoAvisoLote.contactado]!),
              seccion('Sin teléfono', Icons.phone_disabled_rounded,
                  grupos[EstadoAvisoLote.sinTelefono]!),
              seccion('Pendientes', Icons.schedule_rounded,
                  grupos[EstadoAvisoLote.pendiente]!),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar')),
        ],
      ),
    );
  }

  /// Modo lote: abre el próximo aviso pendiente (con teléfono) en
  /// wa.me; al volver, el snackbar ofrece «Siguiente».
  Future<void> _enviarLote() async {
    final siguiente = _siguienteLote();
    if (siguiente == null) {
      if (mounted) {
        mostrarSnack(context, 'Lote completo: no quedan avisos '
                'pendientes con teléfono.');
      }
      return;
    }
    // 20×20 T3 · S16-08: en el LOTE cada cliente se abre
    // DIRECTO con la plantilla, sin pasar por el editor
    // de mensaje (el editor queda solo en el envío
    // individual): el lote pasa de 3–4 toques por aviso
    // al viaje a WhatsApp y la confirmación.
    await _abrirWhatsapp(siguiente, enLote: true, directo: true);
  }

  /// F3B-03 (1.48): la pasada guiada — un cliente por
  /// pantalla sobre la MISMA población que trabaja el
  /// lote (pendientes con teléfono, en el orden de la
  /// bandeja). Al volver, la bandeja se recarga: las
  /// marcas hechas en la pasada ya viven en SQLite.
  Future<void> _abrirPasadaGuiada() async {
    // A10-11·i: la pasada guiada usa el predicado canónico
    // del envío real, vía _pendientesDeLote().
    final pendientes = ordenarAvisosPasada(_pendientesDeLote());
    if (pendientes.isEmpty) {
      if (mounted) {
        mostrarSnack(context,
            'No quedan avisos pendientes con teléfono.');
      }
      return;
    }
    await Navigator.of(context).push(
      RutaIron(
        builder: (_) => PasadaGuiadaScreen(
          avisos: pendientes,
          alAbrirWhatsApp: _abrirWhatsAppGuiado,
          alYaAvise: (a) => _setAtendido(a, true),
          alCobrar: _irAFichaGuiada,
          // S16-22: al volver de la ficha, la pasada
          // comprueba contra la población recién cargada
          // si el aviso sigue pendiente.
          alVolverDeCobrar: (a) async =>
              _pendientesDeLote().any((p) => _clave(p) == _clave(a)),
        ),
      ),
    );
    if (mounted) _cargar();
  }

  /// F3B-03: abrir WhatsApp DENTRO de la pasada guiada —
  /// sin editor previo y SIN armar la confirmación al
  /// volver de la bandeja: en la pasada el registro es
  /// el toque explícito en «Ya avisé», que es lo que la
  /// pantalla enseña junto al botón de abrir.
  Future<void> _abrirWhatsAppGuiado(Map<String, dynamic> a) async {
    final waNum = normalizarTelefonoWaMe('${a['telefono'] ?? ''}');
    if (waNum.isEmpty) {
      if (mounted) {
        mostrarSnack(context,
            'Este cliente no tiene teléfono registrado.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    final url = Uri.parse(
        'https://wa.me/$waNum?text=${Uri.encodeComponent('${a['mensaje'] ?? ''}')}');
    var ok = false;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp.',
          significado: SignificadoChip.error);
    }
  }

  Future<void> _abrirWhatsapp(Map<String, dynamic> a,
      {bool enLote = false, bool directo = false}) async {
    // A10-30·i (1.50): con una confirmación de envío
    // PENDIENTE, el segundo toque se IGNORA hasta confirmar
    // o cancelar — antes sobrescribía _confirmarAlVolver y
    // la confirmación del primer envío se perdía (el aviso
    // equivocado quedaba por marcar).
    if (_confirmarAlVolver != null) {
      if (mounted) {
        mostrarSnack(context,
            'Hay un envío anterior por confirmar. Confírmalo '
            'o cancélalo antes de abrir otro.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    final waNum = normalizarTelefonoWaMe('${a['telefono'] ?? ''}');
    if (waNum.isEmpty) {
      if (mounted) {
        mostrarSnack(context, 'Este cliente no tiene teléfono registrado.', significado: SignificadoChip.alerta);
      }
      return;
    }
    // W9 (1.20): vista previa editable — el mensaje se
    // puede ajustar para ESTE envío antes de abrir WhatsApp
    // (no cambia la plantilla ni el aviso guardado). Un
    // texto vaciado vuelve al mensaje original.
    // 1.25 Panel 18: con [directo] (toque largo en el botón
    // verde) la PLANTILLA se envía tal cual, sin editor:
    // el recordatorio en 1 toque.
    final editado =
        directo ? '${a['mensaje']}' : await _editarAntesDeEnviar(a);
    if (editado == null || !mounted) return;
    // Pasada 2 de Argón (1.20): al abrir otro aviso, cualquier
    // SnackBar de confirmación anterior muere (su acción ya no
    // corresponde a este contexto).
    ScaffoldMessenger.of(context).clearSnackBars(); // 1.23: tambien la cola (gramatica de avisos)
    final texto =
        editado.trim().isEmpty ? '${a['mensaje']}' : editado;
    final url = Uri.parse(
        'https://wa.me/$waNum?text=${Uri.encodeComponent(texto)}');
    // 1.39 (G-A-52): launchUrl puede devolver false SIN
    // lanzar (WhatsApp desinstalado/bloqueado): cuenta
    // igual que el fallo y NO se arma la confirmación de
    // un viaje que nunca ocurrió (patrón de
    // cumpleanos.dart, corrección 136-320).
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo abrir WhatsApp.', significado: SignificadoChip.error);
      }
      return;
    }
    // Corrección panel 1.13: NO marcar aquí. launchUrl resuelve
    // al abrir WhatsApp, no al volver; marcar al instante
    // dejaba el aviso como contactado aunque no se enviara
    // nada, y el Deshacer expiraba fuera de la app. La
    // confirmación llega en didChangeAppLifecycleState al
    // volver a primer plano.
    if (!mounted) return;
    _confirmarAlVolver = a;
    _confirmarEnLote = enLote;
    // P-GES-62: la confirmación queda también en disco
    // (ver _guardarConfirmacionPendiente).
    unawaited(_guardarConfirmacionPendiente(a, enLote));
  }

  /// 1.36 (136-294): la TARJETA de aviso de vencimiento de
  /// este cliente — imagen+texto por la hoja de compartir
  /// (el botón wa.me de la fila sigue como siempre para el
  /// texto solo). La fecha sale del espejo del cliente; sin
  /// fecha no hay tarjeta de vencimiento que pintar.
  /// Precios: la tarjeta admite el bloque de precios, pero
  /// la bandeja no tiene las tarifas vigentes en el aviso
  /// (trae tipo/nombre/detalle/mensaje) — excepción
  /// nombrada en T_TARJETAS.md: la tarjeta sale sin el
  /// bloque de precios hasta que el aviso los transporte.
  Future<void> _abrirTarjetaAviso(Map<String, dynamic> a) async {
    final cid = (a['cliente_id'] as num?)?.toInt();
    String? ph;
    if (cid != null) {
      final filas = await LocalDb.instance.mirrorPorIds('clientes', [cid]);
      if (filas.isNotEmpty) {
        final v = '${filas.first['pagado_hasta'] ?? ''}'.trim();
        if (v.length >= 10) ph = v.substring(0, 10);
      }
    }
    if (!mounted) return;
    if (ph == null) {
      mostrarSnack(context,
          'Este aviso no tiene fecha de vencimiento para la tarjeta.',
          significado: SignificadoChip.alerta);
      return;
    }
    final compartio = await mostrarCompartirTarjetaWa(
      context,
      tarjeta: TarjetaWaAviso(
        nombre: '${a['nombre'] ?? 'Cliente'}',
        vencimientoIso: ph,
        yaVencido: '${a['tipo']}' == 'vencido',
      ),
      texto: '${a['mensaje'] ?? ''}',
      nombreArchivo: 'tarjeta_aviso',
    );
    // 1.39 G3-04: si la tarjeta se compartió, se pide la
    // confirmación del envío (patrón de Cumpleaños) y se
    // marca el aviso como atendido: sin esto el aviso seguía
    // pendiente y el cliente podía recibirlo dos veces
    // (tarjeta + lote).
    if (!mounted || !compartio) return;
    final confirmado = await _confirmarEnvioTarjeta(
        '${a['nombre'] ?? 'este cliente'}');
    if (!mounted) return;
    if (debeMarcarAtendidoTrasTarjeta(
        compartio: compartio, confirmado: confirmado)) {
      await _setAtendido(a, true);
      if (mounted) {
        mostrarSnack(
          context,
          'Marcado como contactado.',
          accion: 'Deshacer',
          alAccion: () => _setAtendido(a, false),
        );
      }
    }
  }

  /// 1.39 G3-04: confirmación del envío de la tarjeta de
  /// aviso, espejo del _confirmarEnvioWhatsApp de Cumpleaños:
  /// compartir la imagen no prueba que se envió.
  Future<bool> _confirmarEnvioTarjeta(String nombre) async {
    if (!mounted) return false;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Se envió el aviso?'),
        content: Text('La tarjeta de aviso para $nombre se '
            'compartió desde la hoja del sistema. Solo se '
            'marca «Atendido» si confirmas que la enviaste.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No lo envié')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Sí, enviado')),
        ],
      ),
    );
    return r == true;
  }

  /// W9: muestra el editor del mensaje y devuelve el texto
  /// a enviar (null si se cancela).
  Future<String?> _editarAntesDeEnviar(Map<String, dynamic> a) {
    return showDialog<String>(
      context: context,
      builder: (_) => _DialogoEditarMensaje(
        nombre: '${a['nombre'] ?? 'el cliente'}',
        mensaje: '${a['mensaje']}',
      ),
    );
  }

  /// v1.3.8 (1A): marca/desmarca "Atendido" manualmente (SQLite, al
  /// instante). El check tiene su propia área táctil para no abrir
  /// la ficha al tocarlo.
  /// Titular de decisión nº 14 (que el check «Atendido» sea
  /// instantáneo sin confirmación al volver): SIN DECIDIR —
  /// se conserva el comportamiento vigente; no se toca aquí.
  /// A10-28·i (SOL): devuelve si la marca PERSISTIÓ —
  /// antes el fallo de BD se tragaba (void) y la pasada
  /// guiada contaba el aviso como hecho.
  Future<bool> _setAtendido(Map<String, dynamic> a, bool valor) async {
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    final tipo = '${a['tipo']}';
    if (cid <= 0) return false;
    // 1.44 (GES-08): pintado OPTIMISTA del check al toque —
    // antes el check esperaba a que la BD respondiera y el
    // toque parecía muerto. Si la escritura falla, el
    // pintado se revierte y se avisa.
    void pintar(bool v) {
      if (!mounted) return;
      setState(() {
        if (v) {
          _tocados.add(_clave(a));
        } else {
          _tocados.remove(_clave(a));
        }
        // A10-01·i: la clasificación depende de _tocados.
        _invalidarDerivadosWa();
      });
    }

    pintar(valor);
    try {
      if (valor) {
        await LocalDb.instance.marcarAvisoWaContactado(cid, tipo, _hoy);
      } else {
        await LocalDb.instance
            .desmarcarAvisoWaContactado(cid, tipo, _hoy);
      }
    } catch (e) {
      pintar(!valor);
      AppLog.error('bandeja_wa', 'set_atendido_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo guardar la marca de atendido.',
            significado: SignificadoChip.error);
      }
      return false;
    }
    // 1.25 T42: espejo inverso de la marca compartida — un
    // «cumple» atendido aquí marca Felicitado en la pantalla
    // de Cumpleaños (prefs), y desmarcar lo quita.
    if (tipo == 'cumple') {
      try {
        final prefs = await SharedPreferences.getInstance();
        final clave = 'felicitado_${ahoraHabana().year}_$cid';
        if (valor) {
          await prefs.setBool(clave, true);
        } else {
          await prefs.remove(clave);
        }
      } catch (_) {}
    }
    // (El pintado del check ya se hizo al entrar — GES-08.)
    return true;
  }

  /// v1.3.8 (1B): agregar el teléfono sin salir de la
  /// bandeja. 1.25 T122 (F6-16): el diálogo y el guardado
  /// viven en dialogo_telefono.dart, compartidos con
  /// Cumpleaños (estaban copiados).
  Future<void> _agregarTelefono(Map<String, dynamic> a) async {
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    final tel = await dialogoAgregarTelefono(context,
        clienteId: cid, soloDueno: true);
    if (tel != null && mounted) {
      // Actualiza el aviso en memoria para activar el botón wa.me.
      setState(() => a['telefono'] = tel);
    }
  }

  /// P-GES-62: la hoja del aviso — por qué está aquí, su
  /// estado (de la clasificación única), el destino con su
  /// teléfono y el mensaje EXACTO que saldría. Las acciones
  /// viven dentro: WhatsApp, ficha y la marca de atendido.
  void _mostrarDetalleAviso(Map<String, dynamic> a) {
    final clas = _clasificadoDe(a);
    final tel = normalizarTelefonoWaMe('${a['telefono'] ?? ''}');
    final estadoTxt = switch (clas?.estado) {
      EstadoAvisoWa.atendido => 'Atendido hoy',
      EstadoAvisoWa.enviadoSistema => 'Ya lo envió el sistema hoy',
      EstadoAvisoWa.falloActivo =>
        'Pendiente: el envío automático de hoy falló',
      EstadoAvisoWa.sinTelefono => 'Pendiente: sin teléfono registrado',
      EstadoAvisoWa.pendiente => 'Pendiente de enviar',
      null => 'Pendiente de enviar',
    };
    // F3B-22 (1.48): la ventana es la COMÚN de avisos
    // (título y cuerpo completos, metadatos reales y
    // acciones al pie); los textos y las acciones de
    // esta bandeja no cambian. Ningún envío se hace
    // desde aquí: «Abrir WhatsApp» sigue siendo el
    // gesto manual de siempre (wa.me del dueño).
    mostrarVentanaDetalleAviso(
      context,
      titulo: '${a['nombre'] ?? 'Cliente'}',
      icono: Icons.notifications_rounded,
      cuerpo: '${a['mensaje'] ?? ''}',
      metadatos: [
        (etiqueta: 'Por qué', valor: '${a['detalle'] ?? ''}'),
        (etiqueta: 'Estado', valor: estadoTxt),
        (
          etiqueta: 'Destino',
          valor: tel.isEmpty
              ? 'sin teléfono registrado'
              : '${a['telefono']} (WhatsApp)',
        ),
      ],
      acciones: Wrap(
        spacing: AppEspacio.sm,
        children: [
          if (tel.isNotEmpty)
            FilledButton.icon(
              icon: const Icon(Icons.chat_rounded, size: 18),
              label: const Text('Abrir WhatsApp'),
              onPressed: () {
                Navigator.pop(context);
                _abrirWhatsapp(a);
              },
            ),
          // 20×20 T3 · S16-18: la plantilla directa vive
          // como ACCIÓN ROTULADA aquí, en la hoja — el
          // toque largo silencioso de la fila desaparece:
          // ningún envío se salta la revisión sin que el
          // gesto lo diga.
          if (tel.isNotEmpty)
            OutlinedButton.icon(
              icon: const Icon(Icons.send_rounded, size: 18),
              label: const Text('Enviar plantilla sin editar'),
              onPressed: () {
                Navigator.pop(context);
                _abrirWhatsapp(a, directo: true);
              },
            ),
          OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              _irAFicha(a);
            },
            child: const Text('Ver ficha'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await _setAtendido(
                  a, clas?.estado != EstadoAvisoWa.atendido);
            },
            child: Text(clas?.estado == EstadoAvisoWa.atendido
                ? 'Desmarcar atendido'
                : 'Marcar atendido'),
          ),
        ],
      ),
    );
  }

  /// v1.3.8: abre la ficha del cliente al tocar la tarjeta.
  void _irAFicha(Map<String, dynamic> a) {
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    if (cid <= 0) return;
    Navigator.of(context)
        .push(RutaIron(
            builder: (_) => FichaScreen(clienteId: cid)))
        .then((_) => _cargar());
  }

  /// S16-22: la ficha desde la pasada guiada, ESPERADA:
  /// al volver, la bandeja ya recargó y la pasada puede
  /// comprobar si el aviso sigue pendiente.
  Future<void> _irAFichaGuiada(Map<String, dynamic> a) async {
    final cid = (a['cliente_id'] as num?)?.toInt() ?? 0;
    if (cid <= 0) return;
    await Navigator.of(context).push(RutaIron(
        builder: (_) => FichaScreen(clienteId: cid)));
    await _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
        'Avisos WhatsApp de hoy',
        acciones: [
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _cargar,
          ),
        ],
      ),
      body: Column(
        children: [
          // 1.35 (campo nº 13): embebida en el pilar, sin
          // banda — el estado de sync lo dice una sola vez
          // la píldora de la cabecera de la app.
          if (!widget.embebida) const SyncBanner(),
          // v1.13.0: barra de progreso REAL (SQLite) + filtros +
          // modo lote.
          if (!_cargando && AuthService().isOwner && _avisos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Builder(builder: (_) {
                // 1.39 (G-A-53): con filtro o búsqueda
                // activos, el progreso cuenta sobre la
                // lista FILTRADA (la visible y la que el
                // lote trabaja), no sobre el total de hoy;
                // el rótulo ya nombra el filtro aplicado.
                final baseProgreso =
                    (_soloConTelefono || _busqueda.isNotEmpty)
                        ? _avisosFiltrados
                        : _avisos;
                final total = baseProgreso.length;
                // 1.45 (variante B): «hechos» cuenta
                // también lo que el sistema envió solo —
                // para el dueño, ese aviso ya está hecho.
                // P-GES-62: el conteo sale de la
                // clasificación única (_clasificados).
                final hechos = baseProgreso
                    .where((a) => _clasificadoDe(a)?.hecho ?? false)
                    .length;
                final ratio = total > 0 ? hechos / total : 0.0;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // SL-10 G04-5: el botón que RESUME los
                    // controles (progreso + filtros activos)
                    // y los despliega solo a petición.
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$hechos de $total contactados'
                            '${_soloConTelefono ? ' · solo con teléfono' : ''}'
                            '${_busqueda.isNotEmpty ? ' · «$_busqueda»' : ''}',
                            style: AppTexto.secundario.copyWith(
                                color:
                                    AppColores.textoSecundario(context)),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(() =>
                              _controlesAbiertos = !_controlesAbiertos),
                          icon: Icon(
                              _controlesAbiertos
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              size: 18),
                          label: const Text('Controles'),
                        ),
                      ],
                    ),
                    if (_controlesAbiertos) ...[
                      const SizedBox(height: 4),
                      LinearProgressIndicator(value: ratio),
                      const SizedBox(height: 8),
                      Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _busquedaCtrl,
                          decoration: const InputDecoration(
                            hintText: 'Buscar por nombre',
                            prefixIcon: Icon(Icons.search_rounded, size: 20),
                            isDense: true,
                          ),
                          onChanged: (v) => setState(() {
                            _busqueda = v.trim();
                            // A10-01·i: el filtrado cacheado
                            // depende de la búsqueda.
                            _filtradosCache = null;
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text('Con teléfono'),
                        selected: _soloConTelefono,
                        onSelected: (v) => setState(() {
                          _soloConTelefono = v;
                          // A10-01·i: el filtrado cacheado
                          // depende de este filtro.
                          _filtradosCache = null;
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed:
                          _pendientesLote() > 0 ? _enviarLote : null,
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: Text(_pendientesLote() > 0
                          ? 'Enviar en lote (${_pendientesLote()} pendientes)'
                          : 'Lote completo'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // F3B-03 (1.48): la pasada guiada, un
                  // cliente por pantalla — la vía de pie,
                  // con una mano, sin perder el sitio.
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _pendientesLote() > 0
                          ? _abrirPasadaGuiada
                          : null,
                      icon: const Icon(Icons.route_rounded,
                          size: 18),
                      label: const Text('Pasada guiada'),
                    ),
                  ),
                  // 1.25 Panel 13: el resultado por partes
                  // del lote, consultable en cuanto hay
                  // actividad (no solo al terminar).
                  if (_tocados.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _mostrarResumenLote,
                        icon: const Icon(Icons.fact_check_rounded,
                            size: 18),
                        label: const Text('Resultado por partes'),
                      ),
                    ),
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Text(
                          'Mantén pulsado el botón verde de un aviso '
                          'para enviar su plantilla sin editar.',
                          style: AppTexto.minuscula,
                        ),
                      ),
                    ],
                  ],
                );
              }),
            ),
          Expanded(
            child: _cargando
                // 1.25 T114: esqueleto con la forma de la lista.
                ? const Padding(
                    padding: EdgeInsets.all(AppEspacio.lg),
                    child: SkeletonLista(items: 4))
                : !AuthService().isOwner
                    // v1.3.6 (auditoría Argón, Fix 1a): solo el dueño.
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppEspacio.xxl),
                          child: Text(
                            'Esta bandeja es solo para el dueño del gym.',
                            textAlign: TextAlign.center,
                            style: AppTexto.secundario,
                          ),
                        ),
                      )
                    : _avisos.isEmpty && _falloCarga
                    ? EstadoVacio(
                        icono: Icons.cloud_off_rounded,
                        titulo: 'No se pudo cargar la bandeja',
                        subtitulo: 'Los datos de este teléfono no '
                            'respondieron; puede que sí haya '
                            'avisos hoy.',
                        textoAccion: 'Reintentar',
                        onAccion: _cargar,
                      )
                    : _avisos.isEmpty
                    // 1.30 (Oleada D6, UI130-22): el vacío
                    // artesanal pasa al EstadoVacio de la
                    // casa, con el sobre de la lámina.
                    ? const EstadoVacio(
                        ilustracion: 'assets/vacio_sobre.webp',
                        icono: Icons.mark_chat_read_rounded,
                        titulo: 'Sin avisos por hoy.',
                        subtitulo:
                            'Cuando haya cumpleaños, vencimientos '
                            'o cobros del día, aparecerán aquí.',
                      )
                    : _avisosFiltrados.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(AppEspacio.xxl),
                          child: Text(
                            'Ningún aviso coincide con los filtros.',
                            textAlign: TextAlign.center,
                            style: AppTexto.secundario,
                          ),
                        ),
                      )
                    : _listaBandeja(),
          ),
        ],
      ),
    );
  }

  /// 1.49 (A10-02·i): la lista del día como fábricas de
  /// fila aplanadas (franja, bloque de fallos, secciones)
  /// para el ListView.builder de build: solo se construye
  /// lo que entra en pantalla. Mismo orden y contenido
  /// que el ListView con hijos anterior.
  Widget _listaBandeja() {
    final filas = <Widget Function()>[
      () => _franjaResumen(),
      ..._bloqueFallosHoy(),
      for (final seccion in _secciones()) ..._bloqueSeccion(seccion),
    ];
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView.builder(
        padding: const EdgeInsets.all(AppEspacio.lg),
        itemCount: filas.length,
        itemBuilder: (ctx, i) => filas[i](),
      ),
    );
  }

  /// Agrupa los avisos por tipo en el orden de la bandeja.
  /// v1.3.8 (1C): Vencidos > Vencen hoy > Por vencer > Recibos > Cumpleaños.
  /// v1.13.0: sobre los avisos FILTRADOS (teléfono + búsqueda).
  List<({String tipo, String titulo, IconData icono})> _secciones() {
    // SL-10 G04-11: UN solo lenguaje de icono en la
    // bandeja — la familia Material «rounded» de la
    // casa. Fuera los emojis que duplicaban al icono en
    // los títulos de sección y el único icono «outline»
    // (error_outline) entre todos los «rounded».
    const orden = [
      (
        tipo: 'vencido',
        titulo: 'Vencidos',
        icono: IconosCasa.error, // 1.36 (136-277): glifo canónico de error
      ),
      (
        tipo: 'vence_hoy',
        titulo: 'Vencen hoy',
        icono: Icons.warning_amber_rounded
      ),
      (
        tipo: 'por_vencer',
        titulo: 'Por vencer',
        icono: Icons.schedule_rounded
      ),
      (
        tipo: 'recibo',
        titulo: 'Recibos de hoy',
        icono: Icons.receipt_long_rounded
      ),
      (tipo: 'cumple', titulo: 'Cumpleaños hoy', icono: Icons.cake_rounded),
    ];
    return [
      for (final o in orden)
        if (_avisosFiltrados.any((a) => a['tipo'] == o.tipo)) o,
      // P-GES-62: sección «Otros avisos» — un tipo que la
      // bandeja no conoce se cuenta en la franja y en el
      // progreso; sin esta sección quedaba contado pero
      // SIN tarjeta, invisible e inatendible.
      if (_avisosFiltrados.any(
          (a) => !tiposSeccionBandejaWa.contains('${a['tipo']}')))
        (
          tipo: 'otros',
          titulo: 'Otros avisos',
          icono: Icons.mark_chat_unread_rounded
        ),
    ];
  }

  /// 1.45 (variante B): la franja-resumen del día —
  /// cuántos avisos hay, cuántos ya salieron (a mano o
  /// por el sistema) y cuántos quedan; si el registro
  /// respondió, los problemas automáticos del día se
  /// suman en rojo al final de la misma línea.
  Widget _franjaResumen() {
    final total = _avisos.length;
    // P-GES-62: la franja deriva de la clasificación única.
    final hechos = _clasificados.where((c) => c.hecho).length;
    final quedan = total - hechos;
    final problemas = _registro?.problemas ?? 0;
    final estilo = AppTexto.secundario
        .copyWith(color: AppColores.textoSecundario(context));
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: 'Hoy: $total aviso${total == 1 ? '' : 's'}',
                style: estilo.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColores.texto(context))),
            TextSpan(text: ' · $hechos enviados', style: estilo),
            TextSpan(text: ' · $quedan por enviar', style: estilo),
            if (problemas > 0)
              TextSpan(
                  text: ' · $problemas con problema',
                  style: estilo.copyWith(
                      color: AppColores.alerta,
                      fontWeight: FontWeight.w600)),
            if (_registroNoLeido)
              TextSpan(
                  text: ' · No se pudo leer el registro de envíos '
                      'automáticos: revisa antes de reenviar',
                  style: estilo.copyWith(
                      color: AppColores.alerta,
                      fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  /// 1.45 (variante B): la sección «Falló hoy» — los
  /// envíos automáticos que no llegaron (fallo, número
  /// sin WhatsApp o sin teléfono), con su motivo en
  /// llano y «Reintentar» cuando el aviso manual del
  /// mismo cliente está en la bandeja: reintentar es
  /// enviarlo a mano por el camino de siempre.
  /// A10-02·i: devuelve fábricas de fila (ver _listaBandeja).
  List<Widget Function()> _bloqueFallosHoy() {
    final reg = _registro;
    if (reg == null || reg.fallosHoy.isEmpty) return const [];
    return [
      () => Padding(
        padding:
            const EdgeInsets.only(top: AppEspacio.sm, bottom: AppEspacio.sm),
        child: Row(
          children: [
            Icon(IconosCasa.error, color: AppColores.alerta, size: 20),
            const SizedBox(width: 8),
            Text('Falló hoy (${reg.fallosHoy.length})',
                style: AppTexto.subtitulo),
          ],
        ),
      ),
      for (final e in reg.fallosHoy) () => _tarjetaFallo(e),
      () => const SizedBox(height: AppEspacio.sm),
    ];
  }

  Widget _tarjetaFallo(EnvioAutomatico e) {
    // El aviso manual del mismo cliente, si está en la
    // bandeja de hoy: es el camino de reintento.
    Map<String, dynamic>? avisoManual;
    if (e.clienteId != null) {
      for (final a in _avisos) {
        if ((a['cliente_id'] as num?)?.toInt() == e.clienteId) {
          avisoManual = a;
          break;
        }
      }
    }
    final puedeReintentar = avisoManual != null &&
        normalizarTelefonoWaMe('${avisoManual['telefono'] ?? ''}')
            .isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        child: Row(
          children: [
            AvatarClienteConFoto(nombre: e.nombre, fotoStorage: null),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.nombre,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                      '${e.rotuloTipo}'
                      '${e.fechaEnvio != null ? ' · ${_horaCorta(e.fechaEnvio!)}' : ''}',
                      style: AppTexto.metadato.copyWith(
                          color:
                              AppColores.textoSecundario(context))),
                  Text(
                      e.estado == 'fallido'
                          ? 'Falló · ${e.rotuloProblema}'
                          : e.rotuloProblema,
                      style: AppTexto.minuscula
                          .copyWith(color: AppColores.alerta)),
                ],
              ),
            ),
            if (puedeReintentar)
              TextButton(
                onPressed: () => _abrirWhatsapp(avisoManual!),
                child: const Text('Reintentar'),
              ),
          ],
        ),
      ),
    );
  }

  /// 1.45 (variante B): el conteo vivo de la cabecera de
  /// grupo — cuántos del grupo tienen teléfono (o si el
  /// sistema ya los envió todos, en Recibos/Cumpleaños).
  String _conteoSeccion(
      String tipo, List<Map<String, dynamic>> items) {
    if (items.isEmpty) return '';
    if ((tipo == 'recibo' || tipo == 'cumple') &&
        items.every(_enviadoSistema)) {
      return ' · enviados por el sistema';
    }
    final conTel = items
        .where((a) =>
            normalizarTelefonoWaMe('${a['telefono'] ?? ''}')
                .isNotEmpty)
        .length;
    if (conTel == items.length) return ' · todos con teléfono';
    if (conTel == 0) return ' · ninguno con teléfono';
    return ' · $conTel con teléfono';
  }

  /// A10-02·i: devuelve fábricas de fila (ver _listaBandeja).
  List<Widget Function()> _bloqueSeccion(
      ({String tipo, String titulo, IconData icono}) seccion) {
    // P-GES-62: «otros» agrupa todo tipo sin sección propia.
    final items = seccion.tipo == 'otros'
        ? _avisosFiltrados
            .where((a) => !tiposSeccionBandejaWa.contains('${a['tipo']}'))
            .toList()
        : _avisosFiltrados.where((a) => a['tipo'] == seccion.tipo).toList();
    // v1.13.0: subgrupos de atraso dentro de Vencidos (1–7 / 8–30
    // días), por el campo numérico dias_atraso del aviso.
    // P-GES-62: el subgrupo sale de grupoAtrasoVencidoWa y
    // el aviso SIN dias_atraso tiene el suyo («Sin dato de
    // atraso»): antes el 0 por defecto lo colaba en «1–7
    // días» con una antigüedad inventada.
    // A10-16·i: la cabecera de sección y los subgrupos se
    // construyen una vez aquí dentro (antes la cabecera se
    // escribía dos veces y cada subgrupo repetía la misma
    // estructura padding + título + tarjetas).
    Widget Function() cabecera() => () => Padding(
          padding:
              const EdgeInsets.only(top: AppEspacio.sm, bottom: AppEspacio.sm),
          child: Row(
            children: [
              Icon(seccion.icono,
                  color: AppColores.textoSecundario(context), size: 20),
              const SizedBox(width: 8),
              Text('${seccion.titulo} (${items.length})${_conteoSeccion(seccion.tipo, items)}',
                  style: AppTexto.subtitulo),
            ],
          ),
        );
    List<Widget Function()> subgrupo(
        String titulo, List<Map<String, dynamic>> grupo,
        {bool primero = false}) {
      if (grupo.isEmpty) return const [];
      return [
        () => Padding(
              padding: primero
                  ? const EdgeInsets.only(bottom: AppEspacio.xs)
                  : const EdgeInsets.only(
                      bottom: AppEspacio.xs, top: AppEspacio.xs),
              child: Text(titulo,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
        for (final a in grupo) () => _tarjeta(a),
      ];
    }

    if (seccion.tipo == 'vencido') {
      final recientes = items
          .where((a) => grupoAtrasoVencidoWa(a) == 'recientes')
          .toList();
      final viejos =
          items.where((a) => grupoAtrasoVencidoWa(a) == 'viejos').toList();
      // 1.36 (136-238): la banda +30d entra en la Bandeja con
      // subgrupo propio — el rótulo «8–30 días» no puede
      // cubrir a los de 31+.
      final graves =
          items.where((a) => grupoAtrasoVencidoWa(a) == 'graves').toList();
      final sinDato =
          items.where((a) => grupoAtrasoVencidoWa(a) == 'sin_dato').toList();
      return [
        cabecera(),
        ...subgrupo('Hace 1–7 días', recientes, primero: true),
        ...subgrupo('Hace 8–30 días', viejos),
        ...subgrupo('Hace más de 30 días', graves),
        ...subgrupo('Sin dato de atraso', sinDato),
        () => const SizedBox(height: AppEspacio.sm),
      ];
    }
    return [
      cabecera(),
      for (final a in items) () => _tarjeta(a),
      () => const SizedBox(height: AppEspacio.sm),
    ];
  }

  Widget _tarjeta(Map<String, dynamic> a) {
    final clave = _clave(a);
    final atendido = _tocados.contains(clave);
    final tieneTelefono =
        normalizarTelefonoWaMe('${a['telefono'] ?? ''}').isNotEmpty;
    // DES-TU-04 (1.38): el atendido se dice UNA vez (el
    // círculo de la izquierda + «Atendido»); fuera la
    // opacidad 0.55 que dejaba el texto ilegible (mismo
    // criterio que 136-592 en Cumpleaños) y fuera el
    // tercer check junto al nombre.
    final contenido = Padding(
        padding: const EdgeInsets.only(bottom: AppEspacio.sm),
        child: Tarjeta(
          child: Row(
            children: [
              // v1.3.8 (1A): check con su propia área táctil (no abre la ficha).
              // F2C-13 (1.48): el check garantiza 48 dp de
              // área táctil y lleva rótulo accesible.
              Semantics(
                button: true,
                label: atendido
                    ? 'Quitar marca de atendido'
                    : 'Marcar como atendido',
                child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => _setAtendido(a, !atendido),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: Icon(
                    atendido
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 22,
                    color: atendido
                        ? AppColores.exito
                        : AppColores.textoSecundario(context),
                    ),
                  ),
                ),
                ),
              ),
              // 1.30 (Oleada D6, UI130-28): la bandeja era
              // la última lista sin foto — avatar con la
              // foto del aviso (o iniciales, como en
              // Buscar y Vencimientos).
              AvatarClienteConFoto(
                nombre: '${a['nombre'] ?? ''}',
                fotoStorage: a['foto_storage'] as String?,
                fotoLocal: a['foto_local'] as String?,
              ),
              const SizedBox(width: AppEspacio.sm),
              // v1.3.8: tocar la tarjeta abría la ficha.
              // P-GES-62: tocar la tarjeta abre la HOJA DEL
              // AVISO (por qué, estado, destino y mensaje
              // exacto) — la regla de notificaciones de Jc:
              // tocar una notificación abre su explicación
              // con todos sus detalles; la ficha va como
              // acción dentro de la hoja.
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadio.sm),
                  onTap: () => _mostrarDetalleAviso(a),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppEspacio.xs),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                  // F2C-13 (1.48): nunca
                                  // «null» y el nombre cede
                                  // con elipsis.
                                  '${a['nombre'] ?? 'Sin nombre'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text('${a['detalle'] ?? ''}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTexto.metadato.copyWith(color: AppColores.textoSecundario(context))),
                        if (atendido)
                          Text('Atendido',
                              style: AppTexto.minuscula.copyWith(color: AppColores.exito, fontWeight: FontWeight.w600)),
                        // 1.45 (variante B): el aviso que el
                        // sistema ya envió solo se dice en
                        // la fila — no hay que reenviarlo.
                        if (!atendido && _enviadoSistema(a))
                          Text(
                              'Enviado por el sistema'
                              '${_horaSistema(a) != null ? ' · ${_horaCorta(_horaSistema(a)!)}' : ''}',
                              style: AppTexto.minuscula.copyWith(
                                  color: AppColores.exito,
                                  fontWeight: FontWeight.w600)),
                        // P-GES-62: el fallo automático de
                        // ESTE aviso (clave tipo+cliente) se
                        // dice en su fila, no solo en la
                        // sección «Falló hoy».
                        if (!atendido &&
                            _clasificadoDe(a)?.estado ==
                                EstadoAvisoWa.falloActivo)
                          Text(
                              'El envío automático falló hoy',
                              style: AppTexto.minuscula.copyWith(
                                  color: AppColores.alerta,
                                  fontWeight: FontWeight.w600)),
                        if (!tieneTelefono)
                          InkWell(
                            onTap: () => _agregarTelefono(a),
                            child: Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text('Sin teléfono registrado · toca para agregar',
                                  style: AppTexto.minuscula.copyWith(
                                      color: AppColores.alerta,
                                      decoration: TextDecoration.underline)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 1.36 (136-294): la tarjeta de aviso (imagen)
              // solo en los avisos de vencimiento; el botón
              // de texto de siempre queda intacto a su lado.
              if (const {'vencido', 'vence_hoy', 'por_vencer'}
                  .contains('${a['tipo']}'))
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadio.xl),
                  onTap: () => _abrirTarjetaAviso(a),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColores.superficie(context),
                      border:
                          Border.all(color: AppColores.borde(context)),
                    ),
                    child: Icon(Icons.image_rounded,
                        color: AppColores.textoSecundario(context),
                        size: 20),
                  ),
                ),
              if (const {'vencido', 'vence_hoy', 'por_vencer'}
                  .contains('${a['tipo']}'))
                const SizedBox(width: 6),
              // Botón WhatsApp: verde reconocible, 1 toque.
              InkWell(
                borderRadius: BorderRadius.circular(AppRadio.xl),
                onTap: tieneTelefono ? () => _abrirWhatsapp(a) : null,
                // S16-18: el toque largo silencioso que
                // enviaba la plantilla sin revisar se
                // retiró — esa vía es ahora la acción
                // rotulada «Enviar plantilla sin editar»
                // de la hoja del aviso.
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tieneTelefono
                        ? AppColores.whatsapp
                        : AppColores.textoSecundario(context)
                            .withValues(alpha: 0.3),
                  ),
                  child: const Icon(Icons.chat_rounded,
                      color: Colors.white, size: 24),
                ),
              ),
            ],
          ),
        ),
    );
    return contenido;
  }
}

/// W9 (1.20): editor del mensaje antes de enviar. Es dueño
/// de su controlador (se descarta con el diálogo) y devuelve
/// el texto al cerrar con «Abrir WhatsApp».
class _DialogoEditarMensaje extends StatefulWidget {
  final String nombre;
  final String mensaje;
  const _DialogoEditarMensaje(
      {required this.nombre, required this.mensaje});

  @override
  State<_DialogoEditarMensaje> createState() =>
      _DialogoEditarMensajeState();
}

class _DialogoEditarMensajeState
    extends State<_DialogoEditarMensaje> {
  late final _ctrl = TextEditingController(text: widget.mensaje);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // P-GES-62: el editor vive en DialogoApp (la gramática
    // de diálogos de la casa, no un AlertDialog suelto) y
    // valida EN LLANO dentro: un texto vacío no es un
    // error mudo — se dice qué pasará (sale el original).
    final vacio = _ctrl.text.trim().isEmpty;
    return DialogoApp(
      titulo: 'Mensaje para ${widget.nombre}',
      iconoTitulo: Icons.edit_note_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctrl,
            maxLines: 8,
            minLines: 3,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration:
                const InputDecoration(border: OutlineInputBorder()),
          ),
          if (vacio)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.sm),
              child: Text(
                'El mensaje quedó vacío: se enviará el texto '
                'original del aviso, sin tus cambios.',
                style: TextStyle(
                    color: AppColores.alertaTexto(context)),
              ),
            ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: const Text('Abrir WhatsApp'),
        ),
      ],
    );
  }
}

/// F3B-03 (1.48): la pasada guiada de avisos — UN cliente
/// por pantalla para hacer la ronda de pie, con una mano:
/// progreso «Cliente n de N» con barra fina, tarjeta
/// centrada con el teléfono VISIBLE y su estado/importe, y
/// zona inferior FIJA con «Abrir WhatsApp» (con el teléfono
/// repetido en pequeño) y «Ya avisé»; «Cobrar» queda como
/// acción discreta que abre la ficha, donde vive el cobro
/// completo (no se reabre aquí). Al terminar, el resumen
/// dice cuántos quedaron registrados en esta pasada.
/// ⚠️ PROPUESTA para el veredicto visual de Jc sobre
/// capturas reales del banco; no se cierra por compilar.
class PasadaGuiadaScreen extends StatefulWidget {
  /// Los avisos pendientes, ya en el orden de la pasada.
  final List<Map<String, dynamic>> avisos;

  /// Abre WhatsApp con el mensaje del aviso (sin marcar
  /// nada: el registro es «Ya avisé»).
  final Future<void> Function(Map<String, dynamic>) alAbrirWhatsApp;

  /// Registra el aviso como avisado/atendido. Devuelve
  /// si el registro PERSISTIÓ (A10-28·i): la pasada solo
  /// cuenta y avanza cuando es verdad.
  final Future<bool> Function(Map<String, dynamic>) alYaAvise;

  /// Acción discreta de cobro: abre el cobro completo del
  /// cliente (su ficha). Null = la acción no se pinta.
  final FutureOr<void> Function(Map<String, dynamic>)? alCobrar;

  /// 20×20 T3 · S16-22: tras volver de cobrar, ¿el aviso
  /// sigue pendiente? Si ya no (el cliente quedó
  /// cobrado), la pasada lo retira antes de permitir
  /// marcarlo «Ya avisé». Null = sin comprobación.
  final Future<bool> Function(Map<String, dynamic>)?
      alVolverDeCobrar;

  const PasadaGuiadaScreen({
    super.key,
    required this.avisos,
    required this.alAbrirWhatsApp,
    required this.alYaAvise,
    this.alCobrar,
    this.alVolverDeCobrar,
  });

  @override
  State<PasadaGuiadaScreen> createState() => _PasadaGuiadaScreenState();
}

class _PasadaGuiadaScreenState extends State<PasadaGuiadaScreen> {
  int _indice = 0;
  int _avisados = 0;
  bool _registrando = false;

  // S16-22: la pasada trabaja sobre su copia de la
  // lista — un cliente cobrado a mitad de pasada SALE
  // de ella, no queda sobre el snapshot fijo.
  late final List<Map<String, dynamic>> _avisos =
      List.of(widget.avisos);

  bool get _terminada => _indice >= _avisos.length;
  Map<String, dynamic> get _actual => _avisos[_indice];

  Future<void> _cobrar() async {
    final a = _actual;
    await widget.alCobrar!(a);
    if (!mounted || widget.alVolverDeCobrar == null) return;
    final sigue = await widget.alVolverDeCobrar!(a);
    if (!mounted || sigue) return;
    setState(() => _avisos.removeAt(_indice));
    mostrarSnack(
      context,
      'Ese cliente ya quedó cobrado: salió de la pasada.',
      significado: SignificadoChip.exito,
    );
  }

  Future<void> _yaAvise() async {
    if (_registrando || _terminada) return;
    setState(() => _registrando = true);
    // A10-28·i (SOL): contar y avanzar SOLO si el registro
    // persistió — antes el finally avanzaba siempre y un
    // fallo de BD dejaba el aviso «avisado» sin estarlo.
    var persistio = false;
    try {
      persistio = await widget.alYaAvise(_actual);
    } catch (_) {
      persistio = false;
    } finally {
      if (mounted) {
        setState(() {
          _registrando = false;
          if (persistio) {
            _avisados++;
            _indice++;
          }
        });
      }
    }
  }

  void _saltar() {
    // A10-28·i (SOL): mientras un registro está en vuelo
    // no se salta (el botón también se deshabilita).
    if (_registrando || _terminada) return;
    setState(() => _indice++);
  }

  @override
  Widget build(BuildContext context) {
    final total = _avisos.length;
    return Scaffold(
      appBar: appBarIron( 'Pasada guiada'),
      body: SafeArea(
        child: _terminada
            ? _resumen(context, total)
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppEspacio.lg, AppEspacio.md, AppEspacio.lg, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Cliente ${_indice + 1} de $total',
                            style: AppTexto.subtitulo
                                .copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          rotuloTipoAvisoLote('${_actual['tipo'] ?? ''}'),
                          style: AppTexto.secundario.copyWith(
                              color: AppColores.textoSecundario(context)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppEspacio.lg),
                    child: LinearProgressIndicator(
                      value: total == 0 ? 0 : _indice / total,
                      minHeight: 4,
                    ),
                  ),
                  Expanded(child: Center(child: _tarjeta(context))),
                  _zonaInferior(context),
                ],
              ),
      ),
    );
  }

  Widget _tarjeta(BuildContext context) {
    final a = _actual;
    final nombre = '${a['nombre'] ?? 'Sin nombre'}';
    final telefono = '${a['telefono'] ?? ''}'.trim();
    final detalle = '${a['detalle'] ?? ''}'.trim();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppEspacio.lg),
      child: Tarjeta(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AvatarCliente(nombre: nombre, tamano: TamanoAvatar.xl),
            const SizedBox(height: AppEspacio.md),
            Text(
              nombre,
              textAlign: TextAlign.center,
              style: AppTexto.titulo,
            ),
            const SizedBox(height: AppEspacio.xs),
            // El teléfono VISIBLE en texto: la regla de la
            // pasada es no abrir WhatsApp a ciegas.
            Text(
              telefono.isEmpty ? 'Sin teléfono' : telefono,
              textAlign: TextAlign.center,
              style: AppTexto.subtitulo.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (detalle.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              Text(
                detalle,
                textAlign: TextAlign.center,
                style: AppTexto.secundario.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _zonaInferior(BuildContext context) {
    final a = _actual;
    final telefono = '${a['telefono'] ?? ''}'.trim();
    // 20×20 T3 · S16-19: sin teléfono no hay envío
    // posible — «Abrir WhatsApp» y «Ya avisé» quedan
    // APAGADOS (antes se podía registrar un aviso nunca
    // enviado) y la pasada ofrece agregar el teléfono en
    // el sitio.
    final sinTelefono = telefono.isEmpty;
    final cidPasada = (a['cliente_id'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sinTelefono && cidPasada > 0) ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.phone_rounded, size: 18),
                label: const Text('Agregar teléfono'),
                onPressed: () async {
                  final tel = await dialogoAgregarTelefono(
                    context,
                    clienteId: cidPasada,
                  );
                  if (tel == null || !mounted) return;
                  setState(() => a['telefono'] = tel);
                },
              ),
            ),
            const SizedBox(height: AppEspacio.sm),
          ],
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: FilledButton(
                    onPressed: sinTelefono
                        ? null
                        : () => widget.alAbrirWhatsApp(a),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Abrir WhatsApp'),
                        if (telefono.isNotEmpty)
                          Text(
                            telefono,
                            style: AppTexto.metadato.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onPrimary
                                    .withValues(alpha: 0.85)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppEspacio.md),
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: OutlinedButton(
                    // S16-19: sin teléfono, «Ya avisé»
                    // también queda apagado.
                    onPressed:
                        (_registrando || sinTelefono) ? null : _yaAvise,
                    child: const Text('Ya avisé'),
                  ),
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // «Cobrar» discreto: abre el cobro COMPLETO
              // (la ficha); «Renovar» no aparece en esta
              // superficie.
              if (widget.alCobrar != null)
                TextButton(
                  // S16-22: cobrar pasa por _cobrar, que
                  // al volver comprueba si el cliente
                  // sigue pendiente y lo retira si ya no.
                  onPressed: _cobrar,
                  child: const Text('Cobrar'),
                )
              else
                const SizedBox.shrink(),
              TextButton(
                onPressed: _registrando ? null : _saltar,
                child: const Text('Saltar este aviso'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resumen(BuildContext context, int total) {
    final quedan = total - _avisados;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppEspacio.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_rounded,
                size: 56, color: AppColores.naranja),
            const SizedBox(height: AppEspacio.md),
            const Text('Pasada terminada', style: AppTexto.titulo),
            const SizedBox(height: AppEspacio.sm),
            Text(
              'Avisaste a $_avisados de $total',
              textAlign: TextAlign.center,
              style: AppTexto.cuerpo,
            ),
            if (quedan > 0) ...[
              const SizedBox(height: AppEspacio.xs),
              Text(
                'Quedaron $quedan sin avisar en esta pasada: '
                'siguen en la bandeja.',
                textAlign: TextAlign.center,
                style: AppTexto.secundario.copyWith(
                    color: AppColores.textoSecundario(context)),
              ),
            ],
            const SizedBox(height: AppEspacio.lg),
            BotonPrimario(
              texto: 'Volver a la bandeja',
              expandido: false,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
