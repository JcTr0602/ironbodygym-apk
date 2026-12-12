/// 🎂 Cumpleaños: pestañas "Próximos 7 días" y "Mes completo".
///
/// v1.3.8: botones "Felicitar" (wa.me, solo saludo) y "Regalar mes +
/// felicitar" (aplica el regalo y abre wa.me con la nueva fecha).
/// Marca "Felicitado" local (felicitado_YYYY_id). El bloqueo
/// anti-duplicado del regalo verifica la operación real en BD,
/// NUNCA el check local (regla crítica de Argón).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../app_log.dart';
import '../auth.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../sync.dart';
import '../tiempo.dart';
import 'buscar.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'widgets.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'dialogo_telefono.dart';

/// 1.39 G3-02 (pata fail-open): decisión del candado anual
/// del regalo a partir de sus dos lecturas (meta anual y
/// pagos de cortesía). SIN red de seguridad: si una lectura
/// falla, la excepción SUBE — quien aplica el regalo debe
/// bloquearse, nunca interpretar el error como «no regalado»
/// (antes los catch devolvían false y un error de SQLite
/// permitía un segundo mes gratis el mismo año).
Future<bool> regaloAplicadoDesdeLecturas({
  required Future<bool> Function() leerMeta,
  required Future<bool> Function() leerCortesias,
}) async {
  if (await leerMeta()) return true;
  return leerCortesias();
}

/// F3B-48: el grupo de fecha de un cumpleaños según los
/// días que faltan desde hoy: 0 = Hoy, 1–7 = Esta semana,
/// más = Este mes. Sin dato de días no hay grupo (null).
String? grupoCumpleanos(int? diasPara) {
  if (diasPara == null) return null;
  if (diasPara <= 0) return 'Hoy';
  if (diasPara <= 7) return 'Esta semana';
  return 'Este mes';
}

class CumpleanosScreen extends StatefulWidget {
  const CumpleanosScreen({super.key});
  @override
  State<CumpleanosScreen> createState() => _CumpleanosScreenState();
}

class _CumpleanosScreenState extends State<CumpleanosScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  List<Map<String, dynamic>> _proximos = [];
  List<Map<String, dynamic>> _mes = [];

  /// 1.41 (pieza 1): el mes que mira la pestaña «Mes
  /// completo». Nace en el mes en curso (el comportamiento
  /// de siempre) y el selector de la pestaña lo mueve a
  /// cualquier mes para planear los regalos con antelación.
  int _mesSel = 1;
  int _anioSel = 2000;

  bool get _mesSelEnCurso {
    final hoy = ahoraHabana();
    return _mesSel == hoy.month && _anioSel == hoy.year;
  }
  Set<String> _felicitados = {};
  Set<int> _regaladosAnio = {};

  /// P-GES-86: la comprobación de regalos de la carga FALLÓ
  /// (triestado): nadie se pinta «no regalado» y el botón de
  /// regalar queda deshabilitado hasta verificar de verdad.
  bool _falloRegalos = false;

  // 1.50 (A6c-10): la pestaña del mes se carga DIFERIDA — al
  // abrir solo se ve «Próximos 7 días» y el mes (con sus 2
  // consultas de regalos) solo se pide en la primera visita
  // a su pestaña. _falloRegalos es la suma de ambas mitades.
  bool _mesPedido = false;
  bool _falloRegalosProx = false;
  bool _falloRegalosMes = false;
  int _mesGen = 0;
  String? _mesClaveCargada;
  // N141-06-03: estados de la pestaña del mes juzgados
  // con el AÑO MIRADO (_anioSel), en sets paralelos a
  // los del año en curso: mirando otro año, las tarjetas
  // no pueden heredar el felicitado/regalado de este.
  Set<String> _felicitadosMes = {};
  Set<int> _regaladosMes = {};
  bool _cargando = true;
  late String _anio;
  // #4 (Argón cumpleaños): regalos en curso por cliente. Sin esto,
  // un doble toque abría dos diálogos y confirmar los dos aplicaba
  // el regalo dos veces (el segundo extendía otros 30 días).
  final Set<int> _regalando = {};

  // 1.26 (auditoría de botones, MEDIA 4 + BAJA): felicitaciones
  // en curso por cliente (sin esto, un doble toque abría
  // WhatsApp dos veces) y fallo de carga distinguible de
  // «sin cumpleaños» (antes una carga fallida se disfrazaba
  // de lista vacía).
  final Set<int> _felicitando = {};
  bool _falloCarga = false;

  static const _meses = [
    '',
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre'
  ];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    // 1.41 (pieza 1): el título sigue a la pestaña y al mes
    // elegido — al cambiar cualquiera de los dos se repinta.
    // 1.49 (A6c-11): el listener solo repinta cuando la
    // pestaña CAMBIA de verdad (antes setState en cada
    // notificación del controlador, incluidos los frames
    // de la animación del swipe: decenas de rebuilds de
    // toda la pantalla por gesto).
    var ultimoIndiceTabs = _tabs.index;
    _tabs.addListener(() {
      if (_tabs.index == ultimoIndiceTabs) return;
      ultimoIndiceTabs = _tabs.index;
      if (mounted) setState(() {});
      // 1.50 (A6c-10): primera visita a la pestaña del mes
      // (o visita con otro mes/año elegido): se pide entonces.
      if (_tabs.index == 1 &&
          (!_mesPedido || _mesClaveCargada != '$_mesSel-$_anioSel')) {
        _mesPedido = true;
        unawaited(_cargarMes());
      }
    });
    final hoy = ahoraHabana();
    _mesSel = hoy.month;
    _anioSel = hoy.year;
    _anio = '${hoy.year}';
    _cargar();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// Clave de "Felicitado": incluye el año para caducar solo (Argón).
  String _claveFelicitado(int id) => _claveFelicitadoDe(id, _anio);

  /// La clave de felicitado de un año DADO: la pestaña
  /// del mes juzga sus tarjetas con el año mirado
  /// (N141-06-03), no siempre con el año en curso.
  String _claveFelicitadoDe(int id, String anio) =>
      'felicitado_${anio}_$id';

  // 1.36 H-C1 (136-588): generación de carga — una
  // respuesta vieja no pisa la lista más nueva.
  int _cargaGen = 0;

  Future<void> _cargar() async {
    // Argón #10-4: _anio se fijaba solo en initState. Si la app
    // quedaba abierta de un año para otro y se refrescaba, las
    // claves de felicitado/regalo usaban el año viejo.
    // 1.36 H-C1 (136-588): el año se FIJA al arrancar la
    // carga y toda la carga usa ese año, no el del campo
    // mutable a mitad de camino.
    final gen = ++_cargaGen;
    final anioFijado = '${ahoraHabana().year}';
    _anio = anioFijado;
    setState(() {
      _cargando = true;
      _falloCarga = false;
    });
    try {
      // Cliente protegido (2026-10-26, Protegido 2 H6): la pantalla
      // de cumpleaños trae regalar, agregar teléfono y WhatsApp;
      // un no-dueño no ve protegidos aquí.
      // 1.38: tampoco salen las cuentas del entorno de prueba
      // (esClienteDePrueba, decisión de Jc 2026-11-20): esta
      // pantalla las listaría como clientas reales.
      final proximos = (await cumpleanosProximos(dias: 7))
          .where((c) => !esVistaProtegida(c) && !esClienteDePrueba(c))
          .toList();
      // 1.41 (pieza 1): la pestaña del mes mira el mes
      // ELEGIDO (el en curso por defecto), no siempre el
      // actual: cumpleanosDelMesAnio compone igual.
      // 1.50 (A6c-10): SOLO si la pestaña del mes ya se pidió
      // (primera visita): al abrir, esta mitad no corre.
      final mes = _mesPedido
          ? (await cumpleanosDelMesAnio(
                  mes: _mesSel, anio: _anioSel))
              .where(
                  (c) => !esVistaProtegida(c) && !esClienteDePrueba(c))
              .toList()
          : <Map<String, dynamic>>[];
      final prefs = await SharedPreferences.getInstance();
      final felicitados = <String>{};
      for (final c in [...proximos, ...mes]) {
        final id = (c['id'] as num?)?.toInt() ?? 0;
        if (prefs.getBool(_claveFelicitado(id)) == true) {
          felicitados.add(_claveFelicitado(id));
        }
      }
      // Regalos ya aplicados este año (verificación en BD, no en el
      // check local — regla crítica de Argón).
      // 1.36 H-C1 (136-593): UNA sola pasada de consultas
      // para todos los ids (antes, 2 consultas por cliente).
      // P-GES-86: los regalos se juzgan por OCURRENCIA (la
      // fecha de celebración de cada tarjeta), no por año
      // civil: cada id viaja con SU ocurrencia ISO.
      final hoyCarga = ahoraHabana();
      final ocurrenciasProx = <int, String>{
        for (final c in proximos)
          if (((c['id'] as num?)?.toInt() ?? 0) > 0)
            (c['id'] as num).toInt(): ocurrenciaIsoDe(DateTime.utc(
                    hoyCarga.year, hoyCarga.month, hoyCarga.day)
                .add(Duration(
                    days: (c['_dias_para'] as num?)?.toInt() ?? 0))),
      };
      final regalados = await _regaladosPorOcurrencia(ocurrenciasProx);
      // N141-06-03: los estados de la pestaña del mes se
      // cargan TAMBIÉN para el año MIRADO (_anioSel): con
      // solo el año en curso, mirando enero de 2027 un
      // regalo de 2026 pintaba «ya regalado» y apagaba el
      // botón de quien no ha recibido nada en 2027.
      final anioMirado = '$_anioSel';
      final felicitadosMes = <String>{};
      for (final c in mes) {
        final id = (c['id'] as num?)?.toInt() ?? 0;
        final clave = _claveFelicitadoDe(id, anioMirado);
        if (prefs.getBool(clave) == true) {
          felicitadosMes.add(clave);
        }
      }
      final ocurrenciasMes = <int, String>{
        for (final c in mes)
          if (((c['id'] as num?)?.toInt() ?? 0) > 0)
            (c['id'] as num).toInt(): ocurrenciaIsoDe(DateTime.utc(
                _anioSel, _mesSel, (c['_dia'] as num?)?.toInt() ?? 1)),
      };
      final regaladosMes = _mesPedido
          ? await _regaladosPorOcurrencia(ocurrenciasMes)
          : <int>{};
      if (_mesPedido) _mesClaveCargada = '$_mesSel-$_anioSel';
      if (!mounted || gen != _cargaGen) return;
      if (mounted) {
        setState(() {
          _proximos = proximos;
          _mes = mes;
          _felicitados = felicitados;
          // P-GES-86: null = NO SE PUDO COMPROBAR — los sets
          // quedan vacíos pero _falloRegalos bloquea regalar:
          // un error de lectura jamás se pinta «no regalado».
          _regaladosAnio = regalados ?? {};
          _felicitadosMes = felicitadosMes;
          _regaladosMes = regaladosMes ?? {};
          // 1.50 (A6c-10): el fallo de regalos suma las dos
          // mitades por separado (la del mes solo cuenta si
          // la pestaña ya se pidió).
          _falloRegalosProx = regalados == null;
          if (_mesPedido) _falloRegalosMes = regaladosMes == null;
          _falloRegalos = _falloRegalosProx || _falloRegalosMes;
          _cargando = false;
        });
      }
    } catch (_) {
      if (mounted && gen == _cargaGen) {
        setState(() {
          _cargando = false;
          _falloCarga = true;
        });
      }
    }
  }

  /// 1.50 (A6c-10): la mitad DIFERIDA de la carga — la
  /// pestaña del mes con sus consultas de regalos. Corre en
  /// la primera visita a la pestaña (o al cambiar el mes
  /// mirado con la pestaña activa); generación propia para
  /// no invalidar la carga principal ni ser invalidada por
  /// ella.
  Future<void> _cargarMes() async {
    final gen = ++_mesGen;
    final mesSelFijado = _mesSel;
    final anioSelFijado = _anioSel;
    try {
      final mes = (await cumpleanosDelMesAnio(
              mes: mesSelFijado, anio: anioSelFijado))
          .where((c) => !esVistaProtegida(c) && !esClienteDePrueba(c))
          .toList();
      final prefs = await SharedPreferences.getInstance();
      final anioMirado = '$anioSelFijado';
      final felicitadosMes = <String>{};
      for (final c in mes) {
        final id = (c['id'] as num?)?.toInt() ?? 0;
        final clave = _claveFelicitadoDe(id, anioMirado);
        if (prefs.getBool(clave) == true) {
          felicitadosMes.add(clave);
        }
      }
      final ocurrenciasMes = <int, String>{
        for (final c in mes)
          if (((c['id'] as num?)?.toInt() ?? 0) > 0)
            (c['id'] as num).toInt(): ocurrenciaIsoDe(DateTime.utc(
                anioSelFijado,
                mesSelFijado,
                (c['_dia'] as num?)?.toInt() ?? 1)),
      };
      final regaladosMes =
          await _regaladosPorOcurrencia(ocurrenciasMes);
      if (!mounted || gen != _mesGen) return;
      setState(() {
        _mes = mes;
        _felicitadosMes = felicitadosMes;
        _regaladosMes = regaladosMes ?? {};
        _falloRegalosMes = regaladosMes == null;
        _falloRegalos = _falloRegalosProx || _falloRegalosMes;
        _mesClaveCargada = '$mesSelFijado-$anioSelFijado';
      });
    } catch (_) {
      if (mounted && gen == _mesGen) {
        setState(() {
          _falloRegalosMes = true;
          _falloRegalos = true;
        });
      }
    }
  }

  /// P-GES-86: los regalados de un conjunto de clientes, cada
  /// uno juzgado por SU ocurrencia (mapa id → ocurrencia ISO),
  /// con el MISMO criterio que [regaloCumpleOcurrenciaAplicado]
  /// (candado por ocurrencia + claves legadas por año +
  /// cortesías dentro de la ventana de la ocurrencia) pero en
  /// una sola pasada de consultas. Devuelve null si CUALQUIER
  /// lectura falla: el llamador NO pinta «no regalado» sobre
  /// un error (antes el catch devolvía el conjunto parcial o
  /// vacío y un fallo de BD habilitaba un segundo regalo).
  Future<Set<int>?> _regaladosPorOcurrencia(
      Map<int, String> ocurrencias) async {
    if (ocurrencias.isEmpty) return {};
    try {
      final d = await LocalDb.instance.db;
      final out = <int>{};
      final clavesPorId = <String, int>{};
      ocurrencias.forEach((id, iso) {
        clavesPorId[claveRegaloCumpleOcurrencia(id, iso)] = id;
        for (final a in aniosLegadosRegaloCumple(iso)) {
          clavesPorId['regalo_cumple_${id}_$a'] = id;
        }
      });
      final claves = clavesPorId.keys.toList();
      final metas = await d.rawQuery(
          'SELECT k FROM meta WHERE k IN '
          '(${List.filled(claves.length, '?').join(',')})',
          claves);
      for (final m in metas) {
        final id = clavesPorId['${m['k']}'];
        if (id != null) out.add(id);
      }
      final ids = ocurrencias.keys.toList();
      final filas = await d.rawQuery(
          'SELECT cliente_id, data FROM pagos WHERE metodo = ? '
          'AND cliente_id IN '
          '(${List.filled(ids.length, '?').join(',')})',
          ['cortesia', ...ids]);
      for (final f in filas) {
        final id = (f['cliente_id'] as num?)?.toInt() ?? 0;
        final iso = ocurrencias[id];
        if (id <= 0 || iso == null || out.contains(id)) continue;
        final p = jsonDecode('${f['data']}') as Map<String, dynamic>;
        if (p['periodo'] == 'personalizado') continue;
        final ocurrencia = DateTime.tryParse(iso);
        final dia =
            DateTime.tryParse(fechaNegocioHabana('${p['fecha'] ?? ''}'));
        if (ocurrencia == null || dia == null) continue;
        if (dia.difference(ocurrencia).inDays.abs() <= 45) out.add(id);
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// La ocurrencia (ISO) de la tarjeta tocada: en Próximos,
  /// hoy + `_dias_para`; en la pestaña del mes, el día mirado
  /// del mes/año elegidos. Es la identidad del regalo
  /// (P-GES-86): la misma ocurrencia dic/ene comparte clave.
  String _ocurrenciaDeFila(Map<String, dynamic> c) {
    final diasPara = (c['_dias_para'] as num?)?.toInt();
    if (diasPara != null) {
      final hoy = ahoraHabana();
      return ocurrenciaIsoDe(
          DateTime.utc(hoy.year, hoy.month, hoy.day)
              .add(Duration(days: diasPara)));
    }
    final dia = (c['_dia'] as num?)?.toInt() ?? 1;
    return ocurrenciaIsoDe(DateTime.utc(_anioSel, _mesSel, dia));
  }

  /// ¿Ya se regaló el mes para ESTA ocurrencia? Criterio
  /// ÚNICO compartido con la ficha ([regaloCumpleOcurrenciaAplicado]
  /// en negocio.dart). NUNCA usa el check "Felicitado" (Argón).
  /// Devuelve null si la LECTURA del candado falla — el
  /// llamador bloquea la aplicación con error visible en vez
  /// de aplicar sobre un «no regalado» inventado (fail-open).
  Future<bool?> _regaloAplicado(int clienteId, String ocurrenciaIso) =>
      regaloCumpleOcurrenciaAplicado(clienteId, ocurrenciaIso);

  /// Marca o desmarca «Felicitado». [anio] es el año de
  /// la clave cuando la marca nace en la pestaña del mes
  /// (la tarjeta tocada juzga con el año MIRADO,
  /// N141-06-03); sin [anio], el año en curso, como
  /// siempre.
  Future<void> _setFelicitado(int id, bool valor,
      {String? anio}) async {
    final prefs = await SharedPreferences.getInstance();
    final anioEfectivo = anio ?? _anio;
    final clave = _claveFelicitadoDe(id, anioEfectivo);
    if (valor) {
      await prefs.setBool(clave, true);
    } else {
      await prefs.remove(clave);
    }
    // 1.25 T42: la marca se COMPARTE con la Bandeja WhatsApp
    // (su marca vive en SQLite por día): felicitar aquí apaga
    // el aviso «cumple» de hoy allí, y desmarcar lo revierte.
    // Antes cada pantalla marcaba en su propio almacén y el
    // cliente podía recibir dos felicitaciones el mismo día.
    // N141-06-03: la marca compartida es de HOY — solo
    // viaja cuando la clave es del año en curso; marcar un
    // año futuro al planear no apaga el aviso de hoy.
    if (anioEfectivo == _anio) {
      try {
        if (valor) {
          await LocalDb.instance
              .marcarAvisoWaContactado(id, 'cumple', hoyHabanaIso());
        } else {
          await LocalDb.instance.desmarcarAvisoWaContactado(
              id, 'cumple', hoyHabanaIso());
        }
      } catch (e) {
        // 1.50 (A6c-39): el catch mudo se acabó — si la
        // marca compartida falla, la Bandeja puede repetir
        // la felicitación: se registra y se avisa.
        AppLog.error('cumpleanos', 'marca_compartida_fallo',
            d: '$e');
        if (mounted) {
          mostrarSnack(context,
              'La felicitación quedó marcada aquí, pero no '
              'se pudo avisar a la bandeja de WhatsApp.',
              significado: SignificadoChip.alerta);
        }
      }
    }
    if (mounted) {
      setState(() {
        if (anioEfectivo == _anio) {
          if (valor) {
            _felicitados.add(clave);
          } else {
            _felicitados.remove(clave);
          }
        }
        if (anioEfectivo == '$_anioSel') {
          if (valor) {
            _felicitadosMes.add(clave);
          } else {
            _felicitadosMes.remove(clave);
          }
        }
      });
    }
  }

  /// 1.26 (auditoría de botones, MEDIA 4): abrir WhatsApp
  /// NO prueba que el mensaje se envió (launchUrl solo
  /// confirma que la app abrió con el texto listo). La
  /// marca «Felicitado» — que además apaga el aviso en la
  /// Bandeja — solo se pone si el usuario confirma el
  /// envío al volver, igual que la Bandeja pregunta el
  /// resultado desde la 1.13.
  Future<bool> _confirmarEnvioWhatsApp(String nombre,
      {String? detalle}) async {
    if (!mounted) return false;
    final r = await showDialog<bool>(
      context: context,
      // P-GES-95 (GES-085 A-15/B-06): diálogo de la casa, sin
      // AlertDialog crudo.
      builder: (ctx) => DialogoApp(
        titulo: '¿Se envió la felicitación?',
        iconoTitulo: Icons.chat_rounded,
        contenido: Text(detalle ??
            'WhatsApp se abrió con el mensaje listo '
                'para $nombre. Solo se marca «Felicitado» si '
                'confirmas que lo enviaste.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No lo envié')),
          BotonPrimario(
              texto: 'Sí, enviado',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    return r == true;
  }

  /// CAMPO-G17 (pieza hermana de la puerta de la ficha):
  /// tras aplicar el regalo, el dueño elige el CANAL de la
  /// felicitación: 'texto' (el wa.me de siempre, solo el
  /// mensaje canónico), 'tarjeta' (la tarjeta póster con la
  /// foto del cliente, por la hoja de compartir del sistema,
  /// con ESE mismo mensaje canónico de acompañamiento) o
  /// null (ahora no). El regalo ya se aplicó UNA sola vez
  /// por la vía de siempre: esto solo elige cómo sale la
  /// felicitación, nunca vuelve a aplicar nada.
  Future<String?> _elegirViaFelicitacion(String nombre) async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      // P-GES-95 (GES-085 A-15/B-06): DialogoApp con icono
      // del sistema, sin emoji en el título ni en el botón.
      builder: (ctx) => DialogoApp(
        titulo: 'Regalo aplicado',
        iconoTitulo: Icons.card_giftcard_rounded,
        contenido: Text('El mes de regalo ya quedó aplicado a '
            '$nombre. ¿Cómo quieres enviarle la felicitación?'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Ahora no')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'texto'),
              child: const Text('Abrir WhatsApp')),
          BotonPrimario(
            texto: 'Enviar con tarjeta',
            onPressed: () => Navigator.pop(ctx, 'tarjeta'),
            expandido: false,
          ),
        ],
      ),
    );
  }

  /// 2B: felicitar por WhatsApp (SOLO saludo, sin mencionar regalo).
  /// 1.26 (BAJA): guarda por cliente, como _regalarYFelicitar.
  Future<void> _felicitar(Map<String, dynamic> c) async {
    final idPre = (c['id'] as num?)?.toInt() ?? 0;
    if (idPre <= 0 || !mounted) return;
    if (!_felicitando.add(idPre)) return;
    try {
      await _felicitarFlujo(c);
    } finally {
      _felicitando.remove(idPre);
    }
  }

  Future<void> _felicitarFlujo(Map<String, dynamic> c) async {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    final nombre = '${c['nombre'] ?? 'Cliente'}';
    // 1.32 (D-1, familia teléfono efectivo): el wa.me sale del
    // teléfono EFECTIVO (movil primero): con el crudo, al
    // migrado (carnet en `telefono`) se le decía «no tiene
    // teléfono» y al de número viejo el saludo le iba a otra
    // persona.
    final waNum = telefonoEfectivoWa(c);
    if (waNum.isEmpty) {
      if (mounted) {
        mostrarSnack(context, 'Este cliente no tiene teléfono registrado.', significado: SignificadoChip.alerta);
      }
      return;
    }
    // Corrección de campo 1.21 (2026-11-02): si el mes ya se
    // regaló este año, la felicitación anuncia el regalo con
    // las dos fechas; el saludo pelado solo va cuando aún no
    // hay regalo (antes, felicitar tras regalar dejaba al
    // cliente sin enterarse del mes ni de su nuevo vencimiento).
    // P-GES-86: el dato sale del criterio ÚNICO por
    // ocurrencia (con la lectura legada por año de respaldo
    // si la fila no trae nacimiento computable).
    final ocurrenciaFelicitar = ocurrenciaCumpleVigente(c, ahoraHabana());
    final regalo = ocurrenciaFelicitar != null
        ? await regaloCumpleDeOcurrencia(
            id, ocurrenciaIsoDe(ocurrenciaFelicitar))
        : await regaloCumpleDelAnio(id);
    final mensaje = regalo != null
        ? mensajeCumpleConRegalo(
            nombre: nombre,
            anteriorIso: regalo['anterior'] as String?,
            nuevoIso: '${regalo['nuevo']}',
          )
        : '¡Feliz cumpleaños, $nombre! 🎂\n'
            'De parte de todo el equipo de Iron Body Gym, '
            'que tengas un día excelente 💪$lineaMensajeAutomatico';
    final url = Uri.parse(
        'https://wa.me/$waNum?text=${Uri.encodeComponent(mensaje)}');
    // 1.36 H-B1 (136-320): launchUrl puede devolver
    // false SIN lanzar (nadie abre el enlace): cuenta
    // igual que el fallo.
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      // F3B-48: el fallo de WhatsApp va en DIÁLOGO
      // PERSISTENTE con reintentar (antes un snack que se
      // borraba solo y la felicitación se perdía de vista).
      if (mounted) {
        // 1.50 (A6c-38): el reintento va DIRECTO al flujo —
        // por _felicitar rebotaba en la guarda, porque el
        // id sigue en _felicitando hasta que ESTE flujo
        // termine (el diálogo se espera dentro de él).
        await _dialogoErrorWhatsApp(nombre, () => _felicitarFlujo(c));
      }
      return;
    }
    // 1.26 (MEDIA 4): la marca espera la confirmación.
    if (await _confirmarEnvioWhatsApp(nombre)) {
      await _setFelicitado(id, true);
    }
  }

  /// F3B-48: diálogo persistente de fallo al abrir
  /// WhatsApp, con reintento de la misma acción.
  Future<void> _dialogoErrorWhatsApp(
      String nombre, Future<void> Function() reintentar) async {
    final otra = await showDialog<bool>(
      context: context,
      // Diálogo de la casa (P-GES-95), persistente hasta
      // que el dueño cierre o reintente.
      builder: (c) => DialogoApp(
        titulo: 'No se pudo abrir WhatsApp',
        iconoTitulo: Icons.chat_rounded,
        contenido: Text(
            'No se pudo abrir WhatsApp para felicitar a $nombre. '
            'Comprueba que WhatsApp está instalado y vuelve a '
            'intentarlo.'),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cerrar'),
          ),
          BotonPrimario(
            texto: 'Reintentar',
            expandido: false,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (otra == true && mounted) {
      await reintentar();
    }
  }

  /// 2C: regalar mes + felicitar. Aplica el regalo (verificando en BD
  /// que no se haya aplicado ya) y abre wa.me con la nueva fecha.
  Future<void> _regalarYFelicitar(Map<String, dynamic> c) async {
    final idPre = (c['id'] as num?)?.toInt() ?? 0;
    if (idPre <= 0 || !mounted) return;
    // Pasada 2 de Argón (1.20): el candado se libera en finally;
    // antes había 6 removes manuales y una excepción intermedia
    // dejaba el cliente bloqueado hasta cerrar la pantalla.
    if (!_regalando.add(idPre)) return;
    try {
      await _regalarYFelicitarFlujo(c, idPre);
    } finally {
      _regalando.remove(idPre);
    }
  }

  Future<void> _regalarYFelicitarFlujo(
      Map<String, dynamic> c, int id) async {
    // #4 (Argón cumpleaños): un solo flujo por cliente (el Set
    // devuelve false si ya está en curso).
    // Misma clase que #10-4: la clave anual del regalo debe usar
    // el año actual, no el de cuando se abrió la pantalla.
    _anio = '${ahoraHabana().year}';
    // P-GES-86: la identidad del regalo es la OCURRENCIA de
    // esta tarjeta, no el año civil en curso.
    final ocurrenciaIso = _ocurrenciaDeFila(c);
    // Bloqueo anti-duplicado: operación real en BD (Argón).
    // 1.39 G3-02: lectura del candado fallida (null) = NO se
    // aplica; se avisa y se sale, igual que si ya estuviera
    // regalado pero con su propio mensaje de error.
    final aplicado1 = await _regaloAplicado(id, ocurrenciaIso);
    if (aplicado1 == null) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo comprobar el regalo de este año. No se aplicó nada; inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    if (aplicado1) {
      if (mounted) {
        mostrarSnack(context, 'Ya se regaló el mes este año.', significado: SignificadoChip.alerta);
      }
      return;
    }
    final nombre = '${c['nombre'] ?? 'Cliente'}';
    // Trae el pagado_hasta actual del espejo.
    final cli = await LocalDb.instance.mirrorPorIds('clientes', [id]);
    final pagadoHastaActual = cli.isNotEmpty
        ? cli.first['pagado_hasta'] as String?
        : null;
    final nuevoHasta = previewHastaDias(pagadoHastaActual, 30);
    final hastaFmt = fmtFecha(nuevoHasta) ?? nuevoHasta;
    final confirmar = await showDialog<bool>(
      context: context,
      // P-GES-95 (GES-085 A-15/B-06): DialogoApp con icono
      // del sistema en vez de emoji en el título.
      builder: (ctx) => DialogoApp(
        titulo: 'Regalar mensualidad',
        iconoTitulo: Icons.card_giftcard_rounded,
        // 1.44 (regalo con resumen): la confirmación enseña
        // el resumen COMPLETO — quién, qué y el vencimiento
        // actual → nuevo. La versión anterior solo decía la
        // fecha nueva: Jc regaló un mes sin querer probando
        // la app (2026-12-03) porque nada le enseñó el
        // efecto antes de subir.
        contenido: Text('A $nombre le regalas 1 mes gratis por '
            'su cumpleaños (30 días).\n\n'
            'Su vencimiento pasa del '
            '${pagadoHastaActual != null ? fmtFecha(pagadoHastaActual) : 'sin vencimiento vigente'} '
            'al $hastaFmt.'),
        acciones: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          BotonPrimario(
            texto: 'Regalar',
            onPressed: () => Navigator.of(ctx).pop(true),
            expandido: false,
          ),
        ],
      ),
    );
    if (confirmar != true) {
      return;
    }
    if (!mounted) {
      return;
    }
    // #4 (Argón cumpleaños): re-chequeo tras confirmar. Otro
    // diálogo del mismo cliente pudo aplicar mientras este
    // esperaba: sin esto, el segundo regalo extendía 30 días más.
    // 1.39 G3-02: el re-chequeo también es fail-closed (null =
    // lectura fallida = no se aplica).
    final aplicado2 = await _regaloAplicado(id, ocurrenciaIso);
    if (aplicado2 == null) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo comprobar el regalo de este año. No se aplicó nada; inténtalo de nuevo.', significado: SignificadoChip.error);
      }
      return;
    }
    if (aplicado2) {
      if (mounted) {
        mostrarSnack(context, 'Ya se regaló el mes este año.', significado: SignificadoChip.alerta);
      }
      return;
    }
    // 1.36 H-C1 (136-590): los cuatro pasos locales del
    // regalo (espejo, op, procedencia y candado anual) van
    // en UNA transacción local: un corte a mitad ya no
    // deja el regalo a medias (antes, awaits sueltos).
    final opUuidRegalo = const Uuid().v4();
    // P-GES-86: desenlaces de la relectura DENTRO de la
    // transacción (candado y vencimiento vigentes al aplicar,
    // no la foto de antes del diálogo).
    var aplicadoEnTxn = false;
    String? hastaPrevioTxn;
    var nuevoHastaFinal = nuevoHasta;
    try {
      final d = await LocalDb.instance.db;
      await d.transaction((txn) async {
        // P-GES-86: re-chequeo del candado DENTRO de la
        // transacción: si otra vía (la ficha) regaló esta
        // ocurrencia mientras el diálogo esperaba, esta
        // transacción no escribe NADA.
        final clavesCandado = <String>[
          claveRegaloCumpleOcurrencia(id, ocurrenciaIso),
          for (final a in aniosLegadosRegaloCumple(ocurrenciaIso))
            'regalo_cumple_${id}_$a',
        ];
        for (final k in clavesCandado) {
          if (await LocalDb.instance.getMeta(k, txn: txn) != null) {
            aplicadoEnTxn = true;
            return;
          }
        }
        // Relectura del vencimiento vigente dentro de la
        // transacción: el nuevo «hasta» se calcula de ESTA
        // foto, no de la de antes del diálogo.
        final filasCli = await txn.query('clientes',
            where: 'id=?', whereArgs: [id], limit: 1);
        if (filasCli.isNotEmpty) {
          try {
            final data = jsonDecode('${filasCli.first['data']}')
                as Map<String, dynamic>;
            hastaPrevioTxn = data['pagado_hasta'] as String?;
          } catch (_) {}
        }
        nuevoHastaFinal = previewHastaDias(hastaPrevioTxn, 30);
        // a) Espejo local.
        await LocalDb.instance
            .updateMirrorPagadoHasta(id, nuevoHastaFinal, txn: txn);
        // b) Op al servidor.
        await LocalDb.instance.queueOp(
          opUuid: opUuidRegalo,
          tipo: 'regalar_mes_cumpleanos',
          payload: {
            'cliente_id': id,
            'fecha': hoyHabanaIso(),
          },
          txn: txn,
        );
        // b1) YS-5 (H5 de la revisión de Argón): el regalo pinta
        // el vencimiento SIN ser un pago — sella SU op como
        // autora del vencimiento vigente. Sin el sello, la
        // procedencia quedaba con el uuid de un pago anterior
        // (quizá ya muerto) y la guarda de identidad de la
        // reversión decidía sobre ese dato podrido.
        await LocalDb.instance
            .registrarProcedenciaPago(id, opUuidRegalo, txn: txn);
        // c) Meta local: candado POR OCURRENCIA (P-GES-86).
        await LocalDb.instance.setMeta(
            claveRegaloCumpleOcurrencia(id, ocurrenciaIso),
            jsonEncode(
                {'anterior': hastaPrevioTxn, 'nuevo': nuevoHastaFinal}),
            executor: txn);
      });
    } catch (_) {
      if (mounted) {
        mostrarSnack(context,
            'No se pudo aplicar el regalo. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (aplicadoEnTxn) {
      if (mounted) {
        mostrarSnack(context, 'Ya se regaló el mes para este cumpleaños.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    // La felicitación y el mensaje usan el vencimiento que la
    // transacción dejó de verdad.
    final pagadoHastaFinal = hastaPrevioTxn ?? pagadoHastaActual;
    unawaited(SyncEngine.instance.push());
    if (mounted) {
      setState(() {
        _regaladosAnio.add(id);
        // N141-06-03: si la pestaña del mes mira el año
        // en curso, su set paralelo es el mismo año: el
        // regalo recién aplicado se pinta también ahí
        // sin esperar a la recarga.
        if ('$_anioSel' == _anio) _regaladosMes.add(id);
      });
    }
    // d) La felicitación del regalo (formato de FichaScreen).
    // #1 (Argón cumpleaños + regla de Jc): el regalo YA se aplicó
    // arriba; sin teléfono NO se devuelve en silencio: se avisa
    // para felicitar en persona.
    // 1.32 (D-1): también con el teléfono EFECTIVO.
    final waNum = telefonoEfectivoWa(c);
    if (!mounted) {
      return;
    }
    // Argón Clientes #9: el mensaje sale de la función
    // CANÓNICA (mensajeCumpleConRegalo, la misma que usa
    // «Felicitar» cuando el regalo ya existe): esta pantalla
    // lo armaba a mano y era un tercer formato. (El formato
    // de la FICHA sí es distinto a propósito: excepción
    // escrita por Jc el 2026-11-01.)
    final mensaje = mensajeCumpleConRegalo(
      nombre: nombre,
      anteriorIso: (pagadoHastaFinal != null &&
              pagadoHastaFinal.length >= 10)
          ? pagadoHastaFinal
          : null,
      nuevoIso: nuevoHastaFinal,
    );
    // CAMPO-G17 (pieza hermana): el regalo YA se aplicó una
    // sola vez arriba; aquí solo se elige el canal de la
    // felicitación. Con tarjeta, la imagen sale por la hoja
    // del sistema con ESTE mismo mensaje canónico de
    // acompañamiento (no el _mensajeRegalo de la ficha: son
    // formatos distintos a propósito, excepción de Jc).
    // ARGON-RESTO-B (B10): el selector de canal se ofrece
    // TAMBIÉN sin teléfono — la tarjeta se comparte por la
    // hoja del sistema y no necesita número; antes el flujo
    // volvía en silencio tras el aviso y a un cliente sin
    // teléfono nunca se le ofrecía la tarjeta desde esta
    // pantalla (desde la ficha, sí).
    final via = await _elegirViaFelicitacion(nombre);
    if (!mounted) {
      return;
    }
    if (via == null) {
      // «Ahora no»: el regalo quedó aplicado; la
      // felicitación se puede hacer en persona o luego.
      // Sin teléfono se conserva el aviso de siempre.
      if (waNum.isEmpty) {
        mostrarSnack(context, 'Regalo aplicado. Este cliente no tiene '
                'teléfono: felicítalo en persona.', significado: SignificadoChip.exito);
      }
      return;
    }
    if (via == 'tarjeta') {
      // B12: la tarjeta se arma con la fila FRESCA leída
      // al aplicar (cli), no con la de cuando se abrió la
      // pantalla: su foto y su pagado_hasta son los
      // vigentes.
      final compartio = await compartirTarjetaRegaloCumple(
        context,
        clienteId: id,
        fila: cli.isNotEmpty ? cli.first : c,
        nombre: nombre,
        hastaFmt: _fechaLarga(nuevoHastaFinal),
        anteriorFmt: (pagadoHastaFinal != null &&
                pagadoHastaFinal.length >= 10)
            ? _fechaLarga(pagadoHastaFinal)
            : null,
        mensaje: mensaje,
      );
      if (!mounted) {
        return;
      }
      // La marca «Felicitado» espera la misma confirmación
      // que la vía de texto (1.26 MEDIA 4): compartir la
      // tarjeta tampoco prueba que se envió.
      // B10: la confirmación solo se pide si la imagen se
      // compartió de verdad — cerrar la previa sin
      // compartir ya no pregunta afirmando que se
      // compartió.
      if (compartio &&
          await _confirmarEnvioWhatsApp(nombre,
              detalle: 'La felicitación con tarjeta para $nombre '
                  'se compartió desde la hoja del sistema. Solo '
                  'se marca «Felicitado» si confirmas que la '
                  'enviaste.')) {
        await _setFelicitado(id, true);
      }
      return;
    }
    // Vía 'texto': sin teléfono no hay wa.me que abrir —
    // el aviso de felicitar en persona, como siempre.
    if (waNum.isEmpty) {
      if (mounted) {
        mostrarSnack(context, 'Regalo aplicado. Este cliente no tiene '
                'teléfono: felicítalo en persona.', significado: SignificadoChip.exito);
      }
      return;
    }
    // Vía 'texto': el wa.me de siempre, intacto.
    final url = Uri.parse(
        'https://wa.me/$waNum?text=${Uri.encodeComponent(mensaje.trim())}');
    // 136-320: el false de launchUrl también es fallo.
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      if (mounted) {
        // F2F-30 (117-20): el fallo de WhatsApp va en error,
        // como al felicitar — no en éxito.
        mostrarSnack(context, 'Regalo aplicado. No se pudo abrir WhatsApp.', significado: SignificadoChip.error);
      }
      return;
    }
    // 1.26 (MEDIA 4): el regalo ya se aplicó (es real);
    // la marca «Felicitado» espera la confirmación del
    // envío, igual que en _felicitarFlujo.
    if (await _confirmarEnvioWhatsApp(nombre)) {
      await _setFelicitado(id, true);
    }
  }

  /// "2026-12-05" → "5 de diciembre".
  String _fechaLarga(String iso) {
    try {
      final d = DateTime.parse(iso.substring(0, 10));
      return '${d.day} de ${_meses[d.month]}';
    } catch (_) {
      return iso;
    }
  }

  /// 1B reutilizado: agregar teléfono sin salir de la
  /// pantalla. 1.25 T122 (F6-16): diálogo y guardado
  /// compartidos en dialogo_telefono.dart.
  Future<void> _agregarTelefono(Map<String, dynamic> c) async {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    final tel = await dialogoAgregarTelefono(context, clienteId: id);
    if (tel != null && mounted) {
      // 1.36 H-C1 (136-593): el teléfono EFECTIVO manda
      // 'movil' primero (telefonoEfectivoWa): se reflejan
      // AMBOS campos para que la tarjeta use el nuevo
      // número ya, sin esperar a la recarga.
      setState(() {
        c['telefono'] = tel;
        c['movil'] = tel;
      });
    }
  }

  /// [mesEnCurso] null = la lista de próximos (su «hoy» lo
  /// marca _dias_para); true/false = la pestaña del mes,
  /// según el mes elegido sea o no el actual. 1.41 (pieza
  /// 1): mirando OTRO mes, un día que coincide en número
  /// con el de hoy NO es «hoy» — la etiqueta dice el día o
  /// si ya cumplió ese mes, sin fingir cercanía.
  String _etiqueta(Map<String, dynamic> c, {bool? mesEnCurso}) {
    final hoy = ahoraHabana();
    final dia = c['_dia'] as int? ?? 0;
    // F2F-30 (117-22): sin día conocido no se pinta «Día 0».
    if (dia <= 0) return 'Sin fecha';
    if (mesEnCurso == false) {
      return c['_paso'] == true ? 'Ya cumplió' : 'Día $dia';
    }
    if (dia == hoy.day) return '¡Hoy!';
    if (c['_paso'] == true) return 'Ya cumplió';
    return 'Día $dia';
  }

  /// 1.41 (pieza 1): mover el mes elegido (flechas del
  /// selector) recargando la pantalla con el nuevo mes.
  void _moverMes(int delta) {
    var m = _mesSel + delta;
    var a = _anioSel;
    while (m < 1) {
      m += 12;
      a--;
    }
    while (m > 12) {
      m -= 12;
      a++;
    }
    setState(() {
      _mesSel = m;
      _anioSel = a;
    });
    _cargar();
  }

  /// 1.41 (pieza 1): el selector de mes de la pestaña —
  /// flechas para el mes vecino y el nombre para saltar a
  /// cualquier mes/año (el selector completo).
  Future<void> _elegirMes() async {
    var anioLocal = _anioSel;
    final elegido = await showDialog<({int mes, int anio})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => DialogoApp(
          titulo: 'Ver cumpleaños de…',
          iconoTitulo: Icons.calendar_month_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded),
                    tooltip: 'Año anterior',
                    onPressed: () => setLocal(() => anioLocal--),
                  ),
                  Text('$anioLocal', style: AppTexto.subtitulo),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded),
                    tooltip: 'Año siguiente',
                    onPressed: () => setLocal(() => anioLocal++),
                  ),
                ],
              ),
              const SizedBox(height: AppEspacio.sm),
              Wrap(
                spacing: AppEspacio.sm,
                runSpacing: AppEspacio.sm,
                children: [
                  for (var m = 1; m <= 12; m++)
                    ChoiceChip(
                      label: Text(_meses[m]),
                      selected: m == _mesSel && anioLocal == _anioSel,
                      onSelected: (_) => Navigator.pop(
                          ctx, (mes: m, anio: anioLocal)),
                    ),
                ],
              ),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ),
    );
    if (elegido == null || !mounted) return;
    if (elegido.mes == _mesSel && elegido.anio == _anioSel) return;
    setState(() {
      _mesSel = elegido.mes;
      _anioSel = elegido.anio;
    });
    _cargar();
  }

  /// La fila del selector sobre la lista del mes: mes y
  /// año que se están mirando, con sus flechas y el salto
  /// al selector completo al tocar el nombre.
  Widget _selectorMes() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.sm, AppEspacio.xs, AppEspacio.sm, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded),
            tooltip: 'Mes anterior',
            onPressed: () => _moverMes(-1),
          ),
          Expanded(
            child: Semantics(
              // F2F-30 (117-24): el centro del selector se anuncia
              // como botón y se toca a 48 dp.
              button: true,
              label: 'Elegir mes y año',
              child: InkWell(
              borderRadius: BorderRadius.circular(AppRadio.md),
              onTap: _elegirMes,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                padding: const EdgeInsets.symmetric(
                    vertical: AppEspacio.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        '${_meses[_mesSel]} de $_anioSel',
                        style: AppTexto.subtitulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down_rounded,
                        size: 20),
                  ],
                ),
                ),
              ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded),
            tooltip: 'Mes siguiente',
            onPressed: () => _moverMes(1),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 1.41 (pieza 1): en la pestaña del mes, el título
    // nombra el mes ELEGIDO; en la de próximos, el actual.
    final mes = _tabs.index == 1
        ? _meses[_mesSel]
        : _meses[ahoraHabana().month];
    return Scaffold(
      // 1.25 T122 (F6-17): appBarIron, la barra compartida.
      appBar: appBarIron(
        'Cumpleaños de $mes',
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Próximos 7 días'),
            Tab(text: 'Mes completo'),
          ],
        ),
      ),
      body: Column(
        children: [
          const SyncBanner(),
          Expanded(
            child: _cargando
                // 1.25 T114: esqueleto con la forma de la lista.
                ? const Padding(
                    padding: EdgeInsets.all(AppEspacio.lg),
                    child: SkeletonLista(items: 3))
                : _falloCarga
                    // 1.26 (BAJA): la carga fallida NO es «sin
                    // cumpleaños»: se dice y se deja reintentar.
                    // F2F-30 (117-11): el fallo es EstadoError (como
                    // en Fiados), no un vacío genérico sin causa.
                    ? EstadoError(
                        titulo: 'No se pudieron cargar los cumpleaños',
                        detalle: 'La lectura de los datos de este '
                            'teléfono falló. Reinténtalo.',
                        onReintentar: _cargar,
                      )
                    : TabBarView(
                    controller: _tabs,
                    children: [
                      // 1.36 H-B2 (136-591): frases COMPLETAS
                      // por pestaña (antes se interpolaba
                      // «en los $etiqueta» y salía «en los
                      // este mes»).
                      _lista(_proximos,
                          vacio: 'en los próximos 7 días',
                          conteo: 'en los próximos 7 días'),
                      // 1.41 (pieza 1): la pestaña del mes
                      // lleva su selector arriba (siempre
                      // visible, también con el mes vacío:
                      // es la puerta para volver a otro).
                      Column(
                        children: [
                          _selectorMes(),
                          Expanded(
                            child: _lista(_mes,
                                vacio: _mesSelEnCurso
                                    ? 'en este mes'
                                    : 'en ${_meses[_mesSel]} '
                                        'de $_anioSel',
                                conteo: _mesSelEnCurso
                                    ? 'este mes'
                                    : 'en ${_meses[_mesSel]}',
                                mesEnCurso: _mesSelEnCurso),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _lista(List<Map<String, dynamic>> items,
      {required String vacio,
      required String conteo,
      bool? mesEnCurso}) {
    if (items.isEmpty) {
      return EstadoVacio(
        ilustracion: 'assets/vacio_pastel.webp',
        icono: Icons.cake_rounded,
        titulo: 'Sin cumpleaños $vacio.',
        subtitulo: 'La fecha sale del carnet de identidad.',
        textoAccion: 'Actualizar',
        onAccion: _cargar,
      );
    }
    // v1.3.8 (2A/2D): el contador refleja las tarjetas visibles.
    // N141-06-03: en la pestaña del mes el conteo juzga
    // con el año MIRADO, igual que sus tarjetas.
    final enMes = mesEnCurso != null;
    final fel = items.where((c) {
      final id = (c['id'] as num?)?.toInt() ?? 0;
      return enMes
          ? _felicitadosMes
              .contains(_claveFelicitadoDe(id, '$_anioSel'))
          : _felicitados.contains(_claveFelicitado(id));
    }).length;
    // F3B-48: grupos por fecha — Hoy / Esta semana / Este
    // mes — SOLO con datos. En la pestaña de próximos los
    // grupos salen de _dias_para; en la del mes, el grupo
    // único es «Este mes» (los días se juzgan contra el mes
    // mirado, no contra hoy).
    // 1.49 (A6c-12): las piezas nacen perezosas
    // (ListView.builder): antes todas las tarjetas del
    // mes se construían de golpe al abrir la pestaña.
    final hijos = <Widget Function()>[
      () => Padding(
        padding: const EdgeInsets.all(AppEspacio.md),
        child: Text(
          // DES-TU-10 (aprobada por Jc 2026-11-21): con cero
          // felicitados, el dato útil es lo que falta.
          fel == 0
              ? '${items.length} por felicitar $conteo'
              : '$fel de ${items.length} felicitados $conteo',
          style: AppTexto.secundario.copyWith(
              color: AppColores.textoSecundario(context)),
        ),
      ),
    ];
    if (enMes) {
      hijos.add(() => _cabeceraGrupoCumple('Este mes'));
      for (final c in items) {
        hijos.add(() => _tarjeta(c, mesEnCurso: mesEnCurso));
      }
    } else {
      for (final g in ['Hoy', 'Esta semana', 'Este mes']) {
        final delGrupo = items
            .where((c) =>
                grupoCumpleanos((c['_dias_para'] as num?)?.toInt()) == g)
            .toList();
        if (delGrupo.isEmpty) continue;
        hijos.add(() => _cabeceraGrupoCumple(g));
        for (final c in delGrupo) {
          hijos.add(() => _tarjeta(c, mesEnCurso: mesEnCurso));
        }
      }
    }
    return RefrescoIron(
      onRefresh: _cargar,
      child: ListView.builder(
        itemCount: hijos.length,
        itemBuilder: (context, i) => hijos[i](),
      ),
    );
  }

  Widget _cabeceraGrupoCumple(String texto) => Padding(
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.md, AppEspacio.sm, AppEspacio.md, AppEspacio.xs),
        child: Text(texto,
            style: AppTexto.subtitulo.copyWith(
                color: AppColores.textoNaranja(context),
                fontWeight: FontWeight.w800)),
      );

  Widget _tarjeta(Map<String, dynamic> c, {bool? mesEnCurso}) {
    final id = (c['id'] as num?)?.toInt() ?? 0;
    // N141-06-03: en la pestaña del mes (mesEnCurso !=
    // null) los estados se juzgan con el AÑO MIRADO: un
    // regalo o una felicitación del año en curso no
    // pinta sobre las tarjetas de otro año. En Próximos
    // manda el año en curso, como siempre.
    final enMes = mesEnCurso != null;
    final felicitado = enMes
        ? _felicitadosMes.contains(_claveFelicitadoDe(id, '$_anioSel'))
        : _felicitados.contains(_claveFelicitado(id));
    final regalado =
        enMes ? _regaladosMes.contains(id) : _regaladosAnio.contains(id);
    // 1.32 (D-1): «tiene teléfono» también por el efectivo —
    // el migrado con número solo en `movil` SÍ tiene.
    final tieneTelefono = telefonoEfectivoWa(c).isNotEmpty;
    final diasPara = c['_dias_para'] as int?;
    // CU1 (estéticas 1.19): el cumpleañero de hoy destaca sobre
    // el resto (misma condición que la etiqueta '¡Hoy!').
    // Panel Terra B3: antes se comparaba solo el día del mes y
    // un cumpleaños del 30 de noviembre destacaba el 30 de octubre.
    final esHoy = diasPara == 0;
    // 1.36 H-B2 (136-592): el felicitado se dice con un chip
    // «Felicitado», no bajando la opacidad de toda la tarjeta
    // (ilegible y sin contraste garantizado).
    return Container(
        decoration: esHoy
            ? BoxDecoration(
                color: AppColores.alerta.withValues(alpha: 0.12),
                border: const Border(
                  left: BorderSide(
                      color: AppColores.alerta, width: 4),
                ),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilaCliente(
        cliente: c,
        avisoChip: felicitado ? 'Felicitado' : null,
        onTap: () => Navigator.of(context)
            .push(RutaIron(
                builder: (_) => FichaScreen(clienteId: id)))
            .then((_) => _cargar()),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (esHoy)
                  Icon(Icons.cake_rounded,
                      size: 16,
                      // P-GES-95 (GES-085 A-13): icono y texto
                      // con el rol *Texto, no el color de relleno.
                      color: AppColores.alertaTexto(context)),
                if (esHoy) const SizedBox(width: 4),
                Text(_etiqueta(c, mesEnCurso: mesEnCurso),
                    style: AppTexto.etiqueta.copyWith(
                        fontWeight: FontWeight.bold,
                        color: esHoy
                            ? AppColores.alertaTexto(context)
                            : null)),
              ],
            ),
            Text(
                '${c['_fecha_cumple']} · Cumple ${c['_cumple']}',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.textoSecundario(context))),
            if (diasPara != null && diasPara > 0)
              Text('en $diasPara día${diasPara == 1 ? '' : 's'}',
                  style: AppTexto.minuscula
                      .copyWith(color: AppColores.exito)),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Check "Felicitado" con su propia área táctil.
                // F2F-30 (117-16): con tooltip y anuncio semántico
                // (antes era un icono mudo que duplicaba el chip).
                Tooltip(
                  message: felicitado
                      ? 'Quitar marca de felicitado'
                      : 'Marcar felicitado',
                  child: Semantics(
                    button: true,
                    label: felicitado
                        ? 'Quitar marca de felicitado'
                        : 'Marcar felicitado',
                    child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadio.lg),
                  // N141-06-03: la marca nace en la tarjeta
                  // que se tocó: en la pestaña del mes la
                  // clave es del año mirado, para que el
                  // check pinte lo que acaba de marcar.
                  onTap: () => _setFelicitado(id, !felicitado,
                      anio: enMes ? '$_anioSel' : null),
                  child: Padding(
                    padding: const EdgeInsets.all(AppEspacio.sm),
                    child: Icon(
                      felicitado
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 20,
                      color: felicitado
                          ? AppColores.exito
                          : AppColores.textoSecundario(context),
                    ),
                  ),
                    ),
                  ),
                ),
                // F3B-48: las acciones WhatsApp y Regalo
                // salen de esta fila de iconos mudos a la
                // SEGUNDA LÍNEA de la tarjeta, como botones
                // icono+texto de 48 dp (ver _accionesCumple
                // bajo la FilaCliente).
              ],
            ),
          ],
        ),
        ),
        _accionesCumple(c,
            tieneTelefono: tieneTelefono, regalado: regalado),
      ],
      ),
    );
  }

  /// F3B-48: la segunda línea de acciones de la tarjeta:
  /// botones icono+texto de 48 dp — «WhatsApp» (o «Agregar
  /// teléfono» sin número) y, solo para el dueño y nunca
  /// para una Cuenta a la Casa, «Regalo» (o «Regalado»,
  /// deshabilitado, cuando ya se aplicó: el estado tras
  /// actuar se lee en el propio botón).
  Widget _accionesCumple(Map<String, dynamic> c,
      {required bool tieneTelefono, required bool regalado}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.md, 0, AppEspacio.md, AppEspacio.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton.icon(
            style: TextButton.styleFrom(
                minimumSize: const Size(48, 48)),
            icon: Icon(
                tieneTelefono
                    ? Icons.chat_rounded
                    : Icons.phone_rounded,
                size: 18,
                color: tieneTelefono
                    ? AppColores.whatsapp
                    : AppColores.textoSecundario(context)),
            label: Text(tieneTelefono ? 'WhatsApp' : 'Agregar teléfono'),
            onPressed: tieneTelefono
                ? () => _felicitar(c)
                : () => _agregarTelefono(c),
          ),
          // v1.7.0 (regla firme de Argón): una Cuenta a la
          // Casa se celebra pero NO recibe «regalo de mes».
          // #1: sin teléfono el regalo SE APLICA IGUAL.
          if (AuthService().isOwner && !esCuentaCasa(c)) ...[
            const SizedBox(width: AppEspacio.sm),
            TextButton.icon(
              style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48)),
              icon: Icon(
                regalado
                    ? Icons.card_giftcard_rounded
                    : Icons.redeem_rounded,
                size: 18,
                color: regalado
                    ? AppColores.alerta
                    : AppColores.naranja,
              ),
              // 1.36 H-C1: ya regalado se DESHABILITA.
              // P-GES-86: sin verificar también — nunca se
              // regala sobre un «no regalado» no comprobado.
              onPressed: (regalado || _falloRegalos)
                  ? null
                  : () => _regalarYFelicitar(c),
              label: Text(_falloRegalos
                  ? 'Sin verificar'
                  : regalado
                      ? 'Regalado'
                      : 'Regalo'),
            ),
          ],
        ],
      ),
    );
  }
}
