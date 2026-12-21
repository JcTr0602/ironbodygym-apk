/// ⚙️ Ajustes: perfil, apariencia, notificaciones, seguridad,
/// datos y acerca de. Organizado por secciones con iconos.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'package:url_launcher/url_launcher.dart';

import '../acceso_bloqueo.dart';
import '../actualizacion_app.dart';
import '../actualizador_controlador.dart';
import '../actualizador_estado.dart';
import '../actualizador_fuente.dart';
import '../auth.dart';
import '../app_log.dart';
import '../comprobantes.dart';
import '../errores_sync.dart';
import '../fotos_cola.dart';
import '../fotos_foreground.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../nomina_calc.dart';
import '../novedades.dart';
import '../perfil.dart';
import '../sis_admin.dart';
import '../sync.dart';
import '../theme.dart';
import '../version_app.dart';
import '../tiempo.dart';
import 'actualizar_app_screen.dart';
import 'app_bar.dart';
import 'aviso_persistente.dart';
import 'avisos.dart';
import 'banda_actualizacion.dart';
import 'cola.dart';
import 'componentes.dart';
import 'dialogo_pin.dart';
import 'foto_elegir.dart';
import 'panel_buscador.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'importar_respaldo.dart';

/// 1.25 T113: el índice de ajustes por sección — la
/// reagrupación fijada (Vibración y Alto contraste en
/// Apariencia; «Sincronizar al abrir» en Datos; la
/// bitácora en Diagnóstico) y la fuente del buscador
/// de ajustes: una sección se enseña si alguno de sus
/// títulos coincide con la búsqueda.
const titulosPorSeccionAjustes = <String, List<String>>{
  'Perfil': ['Nombre visible', 'Usuario', 'Rol', 'Móvil', 'Carnet'],
  'Apariencia': [
    'Tema',
    'Tamaño de letra',
    'Vibración',
    'Alto contraste',
    'Reducir movimiento',
  ],
  'Buscar cliente': ['Deslizar a la derecha', 'Deslizar a la izquierda'],
  'Notificaciones': [
    'Mis avisos',
    'Avisar si llevo sin sincronizar',
    'Cada cuánto avisar',
    'Avisar si falla la sincronización',
  ],
  'Seguridad': [
    'Cambiar contraseña',
    'Vincular a este dispositivo',
    'PIN rápido',
    'Bloqueo automático',
  ],
  'Datos': [
    'Sincronizar al abrir la app',
    'Subida en segundo plano',
    'Exportar respaldo',
    'Importar respaldo',
    'Espacio usado',
    'Limpiar caché de fotos',
    'Resincronizar fotos de clientes',
    'Resincronizar fotos de suplementos',
  ],
  // 1.41 (G41, A1): la tarifa de nómina vive aquí, en
  // App y Reglas — escribe la MISMA clave compartida
  // (pago_entrenador_por_cliente) que leen la Nómina, el
  // servidor y el bot.
  'Nómina': ['Tarifa por cliente'],
  'Diagnóstico': [
    // F2E-10: el índice se construye desde las filas
    // REALES — la sección solo contiene la fila
    // «Bitácora» (sus acciones viven dentro de su hoja).
    // Los tokens «Exportar bitácora» / «Reiniciar
    // bitácora» hacían visible la sección con CERO filas
    // dentro al buscarlos: tarjeta y encabezado vacíos.
    'Bitácora',
  ],
  'Acerca de': [
    'Versión',
    // PORTE 1.43 (P3): la fila del actualizador delta.
    'Actualización',
    // 1.47 (G147-07): una sola puerta «Novedades» (la
    // vitrina de mi versión con el historial dentro).
    'Novedades',
    'Reportar problema',
    'Restablecer ajustes',
  ],
};

/// 1.36 H-B3 (136-834): títulos del índice que en la UI
/// solo se pintan para el dueño — para otro rol no
/// cuentan como «la sección tiene algo que enseñar».
const titulosSoloDuenoAjustes = <String>{
  'Tarifa por cliente',
  'Exportar respaldo',
  'Limpiar caché de fotos',
  'Resincronizar fotos de clientes',
  'Resincronizar fotos de suplementos',
  'Restablecer ajustes',
};

/// ¿El [titulo] de un ajuste coincide con la
/// [consulta] del buscador? Sin búsqueda, todo
/// coincide. Todos los tokens deben estar en el
/// título (normalizado, como el buscador del Panel).
bool coincideBusquedaAjuste(String titulo, String consulta) {
  final q = normalizarTextoPanel(consulta);
  if (q.isEmpty) return true;
  final t = normalizarTextoPanel(titulo);
  return q.split(' ').every((tok) => tok.isEmpty || t.contains(tok));
}

/// ¿La [seccion] tiene algún ajuste visible con la
/// [consulta]? Sin búsqueda, todas se enseñan.
/// 1.36 H-B3 (136-834): la visibilidad se calcula con el
/// ROL — las filas solo-dueño (y la sección Diagnóstico
/// entera) no hacen «visible» una sección para un
/// entrenador: la búsqueda no promete secciones vacías.
bool seccionVisibleAjustes(String seccion, String consulta,
    {bool esDueno = true}) {
  if (normalizarTextoPanel(consulta).isEmpty) return true;
  if (seccion == 'Diagnóstico' && !esDueno) return false;
  final titulos = titulosPorSeccionAjustes[seccion] ?? const <String>[];
  return titulos.any((t) =>
      (esDueno || !titulosSoloDuenoAjustes.contains(t)) &&
      coincideBusquedaAjuste(t, consulta));
}

class AjustesScreen extends StatefulWidget {
  /// 1.50 B8b-09: sección a la que bajar al abrir ('perfil'
  /// | 'respaldo') — las acciones del menú de la cabecera
  /// («Mi perfil y ajustes» y «Respaldo») aterrizaban en
  /// el mismo Ajustes sin foco y había que buscar la
  /// sección a mano en una lista larguísima.
  final String? seccionInicial;

  const AjustesScreen({super.key, this.seccionInicial});
  @override
  State<AjustesScreen> createState() => _AjustesScreenState();
}

class _AjustesScreenState extends State<AjustesScreen> {
  final _auth = AuthService();

  // 1.50 B8b-09: foco de sección inicial (ver AjustesScreen).
  final ScrollController _scrollAjustes = ScrollController();
  final GlobalKey _claveSeccionPerfil = GlobalKey();
  final GlobalKey _claveSeccionRespaldo = GlobalKey();

  /// Baja hasta la sección inicial pedida: la lista es
  /// perezosa, así que se avanza por tramos hasta que la
  /// sección existe y entonces se la trae a la vista.
  Future<void> _enfocarSeccionInicial() async {
    final destino = widget.seccionInicial;
    if (destino == null) return;
    final clave = destino == 'respaldo'
        ? _claveSeccionRespaldo
        : _claveSeccionPerfil;
    for (var intento = 0; intento < 16 && mounted; intento++) {
      final ctx = clave.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(ctx,
            duration: AppMovimiento.larga,
            alignment: 0.05);
        return;
      }
      if (!_scrollAjustes.hasClients) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }
      final pos = _scrollAjustes.position;
      if (pos.pixels >= pos.maxScrollExtent) return;
      _scrollAjustes.jumpTo(
          (pos.pixels + 500).clamp(0.0, pos.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
    }
  }
  final _perfil = PerfilService.instance;
  // 1.23: estado nativo de la exención de batería (null =
  // aún comprobando). Se refresca al abrir Ajustes y al volver
  // del diálogo del sistema.
  // 1.24.2: enum de tres estados (null = aún comprobando).
  EstadoExencionBateria? _exencionBateria;
  File? _avatar;
  String? _nombreVisible;
  String? _movil;
  String? _carnet;
  bool _recordatorio = true;
  int _horasAviso = 8;
  bool _avisoFalloSync = true;
  bool _autoSync = true;
  bool _vibracion = true; // v1.2.5 (3.2)
  bool _altoContraste = false; // v1.2.5 (3.4)
  bool _reducirMovimiento = false; // 1.35 (UI-20)
  bool _vincular = false;
  bool _tienePin = false;
  // Y2 (D-01): el guardado del PIN está dañado (v2
  // malformado de la 1.35/1.36): cambiarlo o quitarlo no
  // puede exigir verificar el actual, que es imposible.
  bool _pinDanado = false;
  String _tema = 'sistema';
  double _tamanoLetra = 1.0;
  // Yunque 3 (K3-4): la escala del SISTEMA (la de
  // accesibilidad del teléfono), para anunciar la escala
  // EFECTIVA en el deslizador de letra. Ojo: la de
  // MediaQuery en esta app ya es la efectiva (main.dart la
  // compone), así que la del sistema se lee del dispatcher.
  double get _escalaSistema =>
      WidgetsBinding.instance.platformDispatcher.textScaleFactor;
  int _bloqueoMinutos = 0;
  String _swipeDer = 'cobrar'; // Bloque 1: deslizar en Buscar
  String _swipeIzq = 'ninguna';
  String? _espacioTexto;
  // PORTE 1.43 (P3): la foto del actualizador para el
  // subtítulo de la fila «Actualización» — la oferta y
  // el estado que el GestorSesionActualizacion conoce
  // al abrir Ajustes. (F2E-01: null/null ya NO es
  // «al día» por defecto; manda `_actualizacionComprobada`.)
  OfertaActualizacion? _ofertaActualizacion;
  EstadoDescarga? _estadoActualizacion;
  // F2E-01: la última comprobación de actualización
  // RESPONDIÓ (desenlace de `descubrir()`, F1F-11). Sin
  // esta marca la fila no puede afirmar «Al día»: un
  // fallo declarado o la ausencia de comprobación se
  // pintan como «Sin comprobar todavía».
  bool _actualizacionComprobada = false;
  // F3B-26: cuándo respondió esa comprobación — la fila
  // dice el veredicto CON su fecha (con la banda
  // reservada a lo obligatorio, esta fila es la única
  // superficie de la actualización opcional).
  DateTime? _actualizacionComprobadaEn;
  // 1.41 (G41, A1): la tarifa de nómina (solo dueño) —
  // el campo y su guardado viven aquí desde que la
  // tarjeta «Tarifa por cliente» salió de Nómina.
  final _tarifaNominaCtrl = TextEditingController();
  bool _guardandoTarifaNomina = false;
  // F2E-09: la tarifa avisa de cambios sin guardar.
  String _tarifaNominaCargada = '';
  // A10-31·a: la tarifa quedó guardada aquí pero su
  // distribución sigue pendiente (visible en la sección).
  bool _tarifaPendienteDistribuir = false;
  // 1.36 H-B3 (136-844): operación larga de Datos/
  // Diagnóstico en curso (clave de la fila): bloquea el
  // resto y pinta el progreso en su fila.
  String? _operandoDatos;

  /// Envuelve una operación larga con la bandera de
  /// ocupado: entra/sale con setState y la fila muestra
  /// el spinner mientras tanto.
  Future<void> _conOperacionDatos(
      String clave, Future<void> Function() op) async {
    if (_operandoDatos != null) return;
    setState(() => _operandoDatos = clave);
    try {
      await op();
    } finally {
      if (mounted) setState(() => _operandoDatos = null);
    }
  }

  bool get _datosOcupado => _operandoDatos != null;

  Widget? _trailingOperacion(String clave) =>
      _operandoDatos == clave
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2))
          : null;
  // (Yunque R2-X1) la carga del perfil terminó (bien o
  // mal): sin esta marca, un fallo a mitad dejaba los
  // valores por defecto EN SILENCIO, indistinguibles de
  // los reales; con ella la pantalla avisa del fallo.
  bool _cargaPerfilFallo = false;

  // 1.36 H-C2 (136-836): archivos que el respaldo NO
  // incluye (fotos/comprobantes solo de este teléfono),
  // contados al abrir: la opción de exportar lo dice
  // antes del toque, no recién en el diálogo.
  int _archivosSinSubir = 0;
  // A10-19·g: el conteo fallido no es un cero verificado:
  // con el fallo marcado, el subtítulo lo dice en vez de
  // pintar el neutro que acompaña al cero real.
  bool _sinSubirFallo = false;

  // F3B-27: el resync de fotos con seguimiento — tras
  // reencolar, el estado vive en una tarjeta persistente
  // de la sección Datos (no en un snack que se borra):
  // cuántas fotos quedaron en cola y a dónde ir a
  // seguirlas. Null = nada en seguimiento.
  ({String tipo, int n})? _resyncEnSeguimiento;

  Future<void> _refrescarSinSubir() async {
    try {
      final (f, c) = await _sinSubirRespaldo();
      if (mounted) {
        setState(() {
          _archivosSinSubir = f + c;
          _sinSubirFallo = false;
        });
      }
    } catch (e) {
      // A10-19·g: el fallo se MARCA (y se registra): el 0
      // que queda en pantalla no es un cero verificado.
      AppLog.error('ajustes', 'sin_subir_conteo_fallo', d: '$e');
      if (mounted) setState(() => _sinSubirFallo = true);
    }
  }

  @override
  void initState() {
    super.initState();
    // 1.50 B8b-09: el foco de sección, tras el primer frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _enfocarSeccionInicial();
    });
    _cargar();
    _refrescarExencionBateria();
    _refrescarSinSubir();
    _refrescarActualizacion();
  }

  /// PORTE 1.43 (P3): lee la oferta y el estado del
  /// gestor de sesión ÚNICO por proceso para el
  /// subtítulo de la fila «Actualización». Es el
  /// enganche mínimo al abrir Ajustes (el otro es home
  /// tras el pull): sin oferta ni estado, la fila dice
  /// «Al día». Defensivo: un fallo no afirma nada y la
  /// fila queda en su subtítulo neutro.
  Future<void> _refrescarActualizacion() async {
    try {
      // F2E-01: el descubrimiento se pide con su
      // desenlace distinguido (`descubrir()`, F1F-11)
      // para que la fila solo afirme «Al día» cuando el
      // servidor respondió de verdad; el controlador
      // sigue siendo el del gestor único por proceso.
      final descubrimiento =
          await FuenteActualizacionRemota().descubrir();
      final controlador =
          await GestorSesionActualizacion.instancia
              .obtener(oferta: descubrimiento.oferta);
      final estado = await controlador.refrescar();
      if (!mounted) return;
      setState(() {
        _actualizacionComprobada = descubrimiento.respondio;
        _actualizacionComprobadaEn =
            descubrimiento.respondio ? ahoraHabana() : null;
        _ofertaActualizacion =
            descubrimiento.oferta ?? controlador.oferta;
        _estadoActualizacion = estado;
      });
    } catch (_) {
      // Sin foto no se afirma nada: la fila queda en
      // «Sin comprobar todavía», nunca en un «Al día»
      // heredado de un valor por defecto.
      if (mounted) {
        setState(() {
          _actualizacionComprobada = false;
          _actualizacionComprobadaEn = null;
        });
      }
    }
  }

  // 1.25 T113: buscador de ajustes.
  String _busquedaAjustes = '';
  final _busquedaAjustesCtrl = TextEditingController();

  @override
  void dispose() {
    _scrollAjustes.dispose();
    _busquedaAjustesCtrl.dispose();
    _tarifaNominaCtrl.dispose();
    super.dispose();
  }

  Future<void> _refrescarExencionBateria() async {
    // A10-26·g (1.50): try/catch con timeout corto (3 s) —
    // desde initState, un canal colgado dejaba el spinner
    // eterno y la tarjeta de aviso suprimida. Ante error o
    // duda se trata como «no exento» (inactiva): la tarjeta
    // de aviso SÍ se muestra, que es lo seguro.
    try {
      final estado = await estadoExencionBateria()
          .timeout(const Duration(seconds: 3));
      if (!mounted) return;
      setState(() => _exencionBateria = estado);
    } catch (e) {
      AppLog.error('ajustes', 'exencion_bateria_fallo', d: '$e');
      if (!mounted) return;
      setState(
          () => _exencionBateria = EstadoExencionBateria.inactiva);
    }
  }

  Future<void> _pedirExencionBateria() async {
    if (_exencionBateria == EstadoExencionBateria.activa) {
      _msgOk('La exención de batería ya está activa en este '
          'teléfono.');
      return;
    }
    // 1.24.2 (auditoría sync M3-H01): cada desenlace dice algo.
    // Antes la petición tragaba los errores y el botón parecía
    // muerto (y faltaba el permiso en el manifiesto).
    final r = await solicitarExencionBateria();
    // Al volver del diálogo del sistema, el estado real manda.
    await _refrescarExencionBateria();
    if (!mounted) return;
    switch (r) {
      case ResultadoPedirExencion.yaActiva:
        _msgOk('La exención de batería ya está activa en este '
            'teléfono.');
      case ResultadoPedirExencion.error:
        // F2E-07: un procedimiento paso a paso no va en un
        // snack transitorio: va en un diálogo que dura lo
        // que su lectura.
        await DialogoApp.confirmar(
          context,
          titulo: 'Actívala a mano',
          mensaje: 'No se pudo abrir el ajuste de batería '
              'del sistema. Hazlo a mano: Ajustes del '
              'teléfono → Batería → Aplicaciones sin '
              'restricción → Iron Body Gym.',
          aceptar: 'Entendido',
          icono: Icons.battery_saver_rounded,
        );
      case ResultadoPedirExencion.pedida:
        if (_exencionBateria != EstadoExencionBateria.activa) {
          _msg(
              'Si el sistema no te mostró el diálogo, actívala '
              'a mano: Ajustes del teléfono, batería, '
              'aplicaciones sin restricción, Iron Body.',
              significado: SignificadoChip.alerta);
        }
    }
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) si una lectura del perfil lanza a
    // mitad, NO se finge que los valores por defecto son
    // los del usuario: se marca el fallo y se avisa.
    // A10-31·a: al abrir Ajustes se reintenta la
    // distribución pendiente de la tarifa y se refresca su
    // visibilidad (la sync también la reintenta al entrar
    // la op en cola y empujarla el motor).
    unawaited(_perfil.reintentarDistribucionTarifa().then((sinPendiente) {
      if (mounted) {
        setState(() => _tarifaPendienteDistribuir = !sinPendiente);
      }
    }));
    try {
      await _cargarDatos();
      // A10-23·g: un reintento BUENO apaga la marca de
      // fallo: antes solo se ponía a true y la tarjeta roja
      // quedaba falsa toda la sesión.
      if (mounted && _cargaPerfilFallo) {
        setState(() => _cargaPerfilFallo = false);
      }
    } catch (e) {
      // El error NO se traga: queda en bitácora.
      AppLog.error('ui', 'carga_fallo', d: '$e');
      if (mounted) {
        setState(() => _cargaPerfilFallo = true);
        _msgError('No se pudo leer tu perfil completo; algunos '
            'valores se ven por defecto. Vuelve a entrar '
            'para reintentar.');
      }
    }
  }

  Future<void> _cargarDatos() async {
    final av = await _perfil.avatarFile();
    final tiene = await av.exists();
    if (!mounted) return;
    setState(() {
      _avatar = tiene ? av : null;
    });
    final nv = await _perfil.getNombreVisible();
    final movil = await _perfil.getMovil();
    final carnet = await _perfil.getCarnet();
    final rec = await _perfil.getRecordatorioSync();
    final horas = await _perfil.getHorasAviso();
    final fallo = await _perfil.getAvisoFalloSync();
    final auto = await _perfil.getAutoSync();
    final vibracion = await _perfil.getVibracion();
    final altoContraste = await _perfil.getAltoContraste();
    final vinc = await _perfil.getVincularDispositivo();
    final pin = await _perfil.getPinHash();
    final tema = await _perfil.getTema();
    final letra = await _perfil.getTamanoLetra();
    final bloq = await _perfil.getBloqueoMinutos();
    final swipeDer = await _perfil.getSwipeBuscarDer();
    final swipeIzq = await _perfil.getSwipeBuscarIzq();
    // 1.41 (G41): la tarifa vigente de nómina (solo
    // dueño): la misma lectura de siempre
    // (getPagoEntrenador → clave compartida).
    final tarifaNomina =
        _auth.isOwner ? await _perfil.getPagoEntrenador() : null;
    if (mounted) {
      setState(() {
        _nombreVisible = nv;
        _movil = movil;
        _carnet = carnet;
        _recordatorio = rec;
        _horasAviso = horas;
        _avisoFalloSync = fallo;
        _autoSync = auto;
        _vibracion = vibracion;
        _altoContraste = altoContraste;
        // 1.35 (UI-20): el notifier es la fuente (se cargó
        // al arrancar con ThemeController.load).
        _reducirMovimiento = ThemeController.reducirMovimiento.value;
        _vincular = vinc;
        _tienePin = pin != null;
        _pinDanado = PerfilService.esPinGuardadoV2Malformado(pin);
        _tema = tema;
        _tamanoLetra = letra;
        _bloqueoMinutos = bloq;
        _swipeDer = swipeDer;
        _swipeIzq = swipeIzq;
        if (tarifaNomina != null) {
          // 20×20 T5 · S13-52: una recarga tras editar OTRO
          // ajuste no pisa una tarifa tecleada sin guardar.
          // Solo se adopta el valor leído cuando el campo
          // está limpio (su texto sigue siendo el último
          // valor cargado); con cambios locales vivos, el
          // tecleo del dueño manda y la marca de «cambios
          // sin guardar» sigue comparando contra lo
          // persistido.
          final campoLimpio = _tarifaNominaCtrl.text.trim() ==
              _tarifaNominaCargada.trim();
          if (campoLimpio) {
            _tarifaNominaCtrl.text = '$tarifaNomina';
            _tarifaNominaCargada = '$tarifaNomina';
          }
        }
      });
    }
  }

  /// 1.41 (G41, A1): guardar la tarifa de nómina. Es la
  /// lógica que vivía en la tarjeta «Tarifa por cliente»
  /// de Nómina, sin tocar una coma: misma validación
  /// (montoTolerante, error VISIBLE si no hay importe),
  /// misma escritura (setPagoEntrenador sobre la clave
  /// compartida pago_entrenador_por_cliente), mismo push
  /// inmediato y el campo conserva el entero guardado.
  Future<void> _guardarTarifaNomina() async {
    // Ronda 17 M4-H1: cambiar la tarifa es solo del dueño.
    if (!_auth.isOwner) return;
    if (_guardandoTarifaNomina) return;
    setState(() => _guardandoTarifaNomina = true);
    final texto = _tarifaNominaCtrl.text.trim().replaceAll(',', '.');
    // (1.36 H-A2 136-796 · GD-028) null ≠ valor válido:
    // un campo vacío o no numérico es ERROR VISIBLE y no
    // guarda nada.
    final tarifa = NominaCalc.montoTolerante(texto);
    if (tarifa == null) {
      if (mounted) setState(() => _guardandoTarifaNomina = false);
      mostrarSnack(context,
          'Escribe la tarifa por cliente (un importe válido) antes de guardar.',
          significado: SignificadoChip.error);
      return;
    }
    if (tarifa <= 0) {
      if (mounted) setState(() => _guardandoTarifaNomina = false);
      mostrarSnack(context, 'Ingresa una tarifa válida',
          significado: SignificadoChip.alerta);
      return;
    }
    // 20×20 T5 · S13-53: nada de truncar en silencio. La
    // tarifa vive como entero; un decimal tecleado se
    // RECHAZA en voz alta (antes 250.9 se guardaba como
    // 250 sin decirlo).
    if (tarifa != tarifa.truncateToDouble()) {
      if (mounted) setState(() => _guardandoTarifaNomina = false);
      mostrarSnack(context,
          'La tarifa debe ser un importe entero en CUP, sin '
          'centavos: revisa el importe antes de guardar.',
          significado: SignificadoChip.error);
      return;
    }
    final nuevaTarifa = tarifa.toInt();
    final anteriorTarifa =
        int.tryParse(_tarifaNominaCargada.trim());
    if (anteriorTarifa != null && nuevaTarifa == anteriorTarifa) {
      if (mounted) setState(() => _guardandoTarifaNomina = false);
      mostrarSnack(context,
          'La tarifa ya es $nuevaTarifa CUP por cliente: '
          'no hay cambios que guardar.');
      return;
    }
    // S13-53: el cambio se CONFIRMA nombrando anterior →
    // nuevo antes de tocar la clave compartida.
    final confirma = await DialogoApp.confirmar(context,
        titulo: '¿Cambiar la tarifa de nómina?',
        mensaje: 'Tarifa anterior: '
            '${anteriorTarifa == null ? 'sin tarifa guardada' : '$anteriorTarifa CUP'} '
            'por cliente.\n'
            'Tarifa nueva: $nuevaTarifa CUP por cliente.\n\n'
            'La nómina se calcula con la tarifa vigente al '
            'armar su foto; revisa los dos importes antes de '
            'guardar.',
        aceptar: 'Guardar tarifa',
        icono: Icons.payments_rounded);
    if (!confirma) {
      if (mounted) {
        setState(() => _guardandoTarifaNomina = false);
      } else {
        _guardandoTarifaNomina = false;
      }
      return;
    }
    if (!mounted) {
      _guardandoTarifaNomina = false;
      return;
    }
    try {
      // A10-31·a: el desenlace distingue guardada aquí de
      // distribuida — si la op no entró en cola, el aviso lo
      // dice («guardada aquí, pendiente de distribuir») y el
      // pendiente queda visible en la sección hasta que entre.
      final resTarifa = await _perfil.setPagoEntrenador(tarifa.toInt());
      if (!mounted) return;
      if (!resTarifa.guardadaLocal) {
        mostrarSnack(context,
            'La tarifa no se pudo guardar en este teléfono.',
            significado: SignificadoChip.error);
        return;
      }
      // Argón Acceso #9: que el cambio viaje ya, no en el
      // próximo evento de sync.
      SyncEngine.instance.push();
      // El estado y el campo conservan el ENTERO guardado
      // (setPagoEntrenador ya guardó toInt()).
      // A10-24·g: la foto «cargada» también se actualiza
      // SOLO tras el éxito: sin esto, el indicador de
      // «Cambios sin guardar» quedaba encendido tras
      // guardar bien (comparaba contra la tarifa vieja).
      setState(() {
        _tarifaNominaCtrl.text = '${tarifa.toInt()}';
        _tarifaNominaCargada = '${tarifa.toInt()}';
        _tarifaPendienteDistribuir = !resTarifa.distribucionEncolada;
      });
      if (resTarifa.distribucionEncolada) {
        mostrarSnack(context, 'Tarifa actualizada',
            significado: SignificadoChip.exito);
      } else {
        mostrarSnack(context,
            'Tarifa guardada aquí, pendiente de distribuir. '
            'Se reintentará al sincronizar.',
            significado: SignificadoChip.alerta);
      }
    } catch (e) {
      AppLog.error('ajustes', 'guardar_tarifa_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar la tarifa: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardandoTarifaNomina = false);
    }
  }

  // 1.36 H-B3 (136-843): los avisos de FALLO llevan el
  // significado de error de forma consistente (antes _msg
  // pintaba todo igual, también los errores).
  void _msg(String t,
      {bool error = false, SignificadoChip? significado}) {
    if (!mounted) return;
    if (error) {
      mostrarSnack(context, t, significado: SignificadoChip.error);
    } else if (significado != null) {
      mostrarSnack(context, t, significado: significado);
    } else {
      mostrarSnack(context, t);
    }
  }

  void _msgOk(String t) =>
      _msg(t, significado: SignificadoChip.exito);

  void _msgError(String t) => _msg(t, error: true);

  /// 1.36 H-B3 (136-837): envoltura de las ESCRITURAS de
  /// ajustes (switches, selectores, deslizador, editores):
  /// si la escritura lanza, hay snack amable y _cargar()
  /// repone los valores persistidos — el control nunca se
  /// queda pintando un valor que no se guardó.
  Future<void> _escrituraAjuste(
      Future<void> Function() escritura) async {
    try {
      await escritura();
    } catch (e) {
      AppLog.error('ajustes', 'escritura_fallo', d: '$e');
      if (!mounted) return;
      mostrarSnack(context,
          'No se pudo guardar el ajuste: ${mensajeErrorAmable(e)}',
          significado: SignificadoChip.error);
      _cargar();
    }
  }

  // ---------- Perfil ----------

  Future<void> _cambiarAvatar() async {
    final origen = await showDialog<ImageSource>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Foto de perfil',
        iconoTitulo: Icons.photo_camera_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading:
                  const Icon(Icons.photo_camera_rounded, size: 24),
              title: const Text('Tomar foto'),
              onTap: () =>
                  Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading:
                  const Icon(Icons.photo_library_rounded, size: 24),
              title: const Text('Elegir de la galería'),
              onTap: () =>
                  Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (origen == null || !mounted) return;
    // Cierre §17 (×30): por la vía segura de la casa
    // (foto_elegir.dart) — try/catch con aviso visible,
    // recuperación con retrieveLostData y guarda
    // anti-doble-toque. Era un pickImage pelado.
    final img = await elegirFotoSegura(
      context,
      origen: origen,
      maxWidth: 800,
      maxHeight: 800,
      imageQuality: 75, // Gemini: compresión obligatoria para Cuba
    );
    if (img == null || !mounted) return;
    // Yunque B (YB-CLI-01): el tramo POST-pick va con
    // try/catch y aviso visible, como en Suplementos y
    // Usuarios — sin él, un fallo de E/S al copiar (p. ej.
    // almacenamiento lleno) moría en silencio en un Future
    // sin dueño (la función se pasa como tear-off) y el
    // entrenador no sabía si la foto se puso o no.
    try {
      final destino = await _perfil.avatarFile();
      // A10-34·g (SOL): copia ATÓMICA — primero a un
      // temporal hermano y renombrado encima al final:
      // la copia directa dejaba el avatar truncado si el
      // proceso moría a mitad (y ese archivo truncado es
      // el que la pantalla lee al abrir).
      final tmpAvatar = File(
          '${destino.path}.tmp-${ahoraHabana().microsecondsSinceEpoch}');
      try {
        await File(img.path).copy(tmpAvatar.path);
        await tmpAvatar.rename(destino.path);
      } catch (_) {
        try {
          await tmpAvatar.delete();
        } catch (_) {}
        rethrow;
      }
      if (!mounted) return;
      // v1.3.1: invalidar caché de Flutter (misma ruta, imagen nueva).
      await FileImage(destino).evict();
      setState(() => _avatar = destino);
      _msg('Foto de perfil actualizada');
    } catch (e) {
      AppLog.error('ajustes', 'avatar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar la foto de perfil.',
            significado: SignificadoChip.error);
      }
    }
  }

  /// A10-25·g (1.50): ante un fallo de escritura de PIN o de
  /// ajustes NO se hace rollback ciego ni se anuncia éxito:
  /// se recarga la configuración REAL desde disco, se muestra
  /// ese estado y se avisa. El estado de seguridad (PIN /
  /// bloqueo) nunca queda ambiguo tras un fallo parcial.
  Future<void> _trasFalloEscrituraAjustes(Object e, String donde) async {
    AppLog.error('ajustes', 'escritura_fallo_$donde', d: '$e');
    await _cargar();
    if (!mounted) return;
    mostrarSnack(context,
        'No se pudo guardar ese cambio. Se muestra la '
        'configuración real guardada en este teléfono.',
        significado: SignificadoChip.error);
  }

  Future<void> _editarTexto({
    required String titulo,
    required String? valorActual,
    required String etiqueta,
    TextInputType teclado = TextInputType.text,
    required Future<void> Function(String?) guardar,
  }) async {
    // 1.28 (M5-A10/R1M5-7): el diálogo es un
    // StatefulWidget con dispose (regla de la casa):
    // el controlador suelto de antes nunca se liberaba.
    final entrada = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoEditarTextoAjustes(
        titulo: titulo,
        valorInicial: valorActual ?? '',
        etiqueta: etiqueta,
        teclado: teclado,
        // 1.36 H-B1 (136-321): el tope de 60 se valida
        // DENTRO del diálogo (antes cerraba y el aviso
        // caía fuera, perdiendo lo tecleado).
        validar: (t) => t.trim().length > 60
            ? 'El texto es demasiado largo (máx. 60 caracteres).'
            : null,
      ),
    );
    if (entrada == null || !mounted) return;
    final texto = entrada.trim();
    // Lote 2 Argón: vacío se normaliza a null (antes guardaba "" y el
    // subtítulo quedaba en blanco en vez de 'Igual que la cuenta';
    // setNombreVisible(null) borra la preferencia).
    // A10-25·g: la escritura va envuelta — ante error se
    // recarga la configuración real, sin éxito fingido.
    try {
      await guardar(texto.isEmpty ? null : texto);
    } catch (e) {
      await _trasFalloEscrituraAjustes(e, 'editar_texto');
      return;
    }
    _cargar();
  }

  Future<void> _editarCampo({
    required String titulo,
    required String? valorActual,
    required String etiqueta,
    required bool Function(String) validar,
    required String errorMsg,
    required Future<void> Function(String) guardar,
  }) async {
    // 1.28 (M5-A10/R1M5-7): StatefulWidget con dispose,
    // como _editarTexto.
    final entrada = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoEditarCampoAjustes(
        titulo: titulo,
        valorInicial: valorActual ?? '',
        etiqueta: etiqueta,
        // 136-321: la validación vive en el diálogo.
        validar: validar,
        errorMsg: errorMsg,
      ),
    );
    if (entrada == null || !mounted) return;
    final v = entrada.trim();
    // A10-25·g: escritura envuelta, como _editarTexto.
    try {
      await guardar(v);
    } catch (e) {
      await _trasFalloEscrituraAjustes(e, 'editar_campo');
      return;
    }
    _cargar();
  }

  String _rolTexto() {
    if (_auth.isOwner) return 'Dueño';
    if (_auth.isAdmin) return 'Administrador';
    return 'Entrenador';
  }

  // ---------- Apariencia ----------

  String _temaEtiqueta(String t) {
    // 1.51 (B5b-16, resto): la etiqueta sigue al estado
    // REAL — con el Modo Sol encendido dice «Sol» (lo
    // visible), no el tema guardado (la función pura
    // vive en theme.dart: etiquetaTemaAjustes).
    return etiquetaTemaAjustes(
        temaGuardado: t,
        modoSolActivo: ThemeController.modoSol.value);
  }

  /// Selector de tema con vista previa (items 7 y 9).
  ///
  /// 1.35 (UI-20): tocar una opción APLICA el tema al
  /// momento — la pantalla de detrás se recolorea con el
  /// diálogo abierto (vista previa de verdad, no solo la
  /// miniatura) — y el diálogo queda abierto: «Guardar»
  /// se lo queda y «Cancelar» vuelve al tema de antes.
  Future<void> _elegirTema() async {
    final previo = _tema;
    var elegido = _tema;
    final guardar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => DialogoApp(
          titulo: 'Tema',
          iconoTitulo: Icons.palette_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _opcionTema(ctx, 'sistema',
                  Icons.brightness_auto_rounded,
                  'Según el sistema', elegido, (v) async {
                elegido = v;
                setLocal(() {});
                await ThemeController.setTema(v);
              }),
              _opcionTema(ctx, 'claro', Icons.light_mode_rounded,
                  'Claro', elegido, (v) async {
                elegido = v;
                setLocal(() {});
                await ThemeController.setTema(v);
              }),
              _opcionTema(ctx, 'oscuro', Icons.dark_mode_rounded,
                  'Oscuro', elegido, (v) async {
                elegido = v;
                setLocal(() {});
                await ThemeController.setTema(v);
              }),
              const SizedBox(height: AppEspacio.sm),
              Text(
                'Al tocar una opción, el tema se aplica ya '
                'como vista previa en toda la app, detrás de '
                'este diálogo: «Usar este tema» lo deja y '
                '«Volver sin cambiar» lo revierte.',
                style: AppTexto.minuscula.copyWith(
                    color: AppColores.textoSecundario(ctx)),
              ),
            ],
          ),
          acciones: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Volver sin cambiar'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Usar este tema'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (guardar == true) {
      setState(() => _tema = elegido);
    } else {
      // Cancelar (o cerrar el diálogo): la vista previa
      // se revierte al tema que había al abrir.
      await ThemeController.setTema(previo);
      if (mounted) setState(() => _tema = previo);
    }
  }

  Widget _opcionTema(
      BuildContext ctx,
      String valor,
      IconData icono,
      String titulo,
      String seleccionado,
      ValueChanged<String> onElegir) {
    final activo = seleccionado == valor;
    final oscuro = valor == 'oscuro';
    return ListTile(
      leading: Icon(icono,
          color: activo ? AppColores.naranja : null),
      title: Text(titulo),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Mini vista previa del tema (item 9).
          // F2E-09: «sistema» se distingue de «claro» —
          // su miniatura va partida en dos mitades.
          Container(
            width: 44,
            height: 28,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadio.sm),
              border: Border.all(
                  color: AppColores.borde(ctx), width: 0.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadio.sm),
              child: valor == 'sistema'
                  ? Row(children: [
                      Expanded(
                          child: Container(
                              color: AppColores.borde(ctx)
                                  .withValues(alpha: 0.4))),
                      Expanded(
                          child: Container(
                              color: AppColores.carbonProfundo)),
                    ])
                  : Container(
                      color: oscuro
                          ? AppColores.carbonProfundo
                          : AppColores.borde(ctx)
                              .withValues(alpha: 0.4),
                      child: Center(
                        child: Container(
                          width: 28,
                          height: 8,
                          decoration: BoxDecoration(
                            borderRadius:
                                BorderRadius.circular(4),
                            color: AppColores.naranja,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          // F2E-09: el hueco del check existe siempre —
          // la miniatura no se desplaza al aparecer.
          SizedBox(
            width: 24,
            child: activo
                ? const Icon(Icons.check_rounded,
                    color: AppColores.naranja)
                : null,
          ),
        ],
      ),
      onTap: () => onElegir(valor),
    );
  }

  // ---------- Bloque 1: deslizables de Buscar ----------

  String _etiquetaSwipe(String v) => switch (v) {
        'cobrar' => 'Cobrar mes',
        'diario' => 'Pago diario',
        'venta' => 'Venta de suplemento',
        'editar' => 'Editar',
        _ => 'Ninguna',
      };

  // SL-9 (G09-6): los selectores de Ajustes (horas de aviso,
  // deslizables de Buscar y bloqueo automático) ya no abren
  // un diálogo simple propio: son el SelectorIron de la casa,
  // en línea, con su icono — y participan del buscador de
  // ajustes como las demás filas (coincideBusquedaAjuste).

  // ---------- Seguridad ----------

  /// Cambio de contraseña dentro de la app.
  Future<void> _cambiarClave() async {
    // 1.28 (M5-A10/R1M5-7): el diálogo es un
    // StatefulWidget con dispose y devuelve los VALORES
    // (antes: tres controladores sueltos sin liberar).
    final datos = await showDialog<
        ({String actual, String nueva, String nueva2})>(
      context: context,
      builder: (_) => const _DialogoCambiarClave(),
    );
    if (datos == null || !mounted) return;
    if (datos.nueva != datos.nueva2) {
      _msg('Las contraseñas nuevas no coinciden');
      return;
    }
    if (datos.nueva.length < 6) {
      _msg('La nueva debe tener al menos 6 caracteres');
      return;
    }
    try {
      await _auth.changePassword(datos.actual, datos.nueva);
      _msg('Contraseña cambiada');
    } catch (e) {
      // 1.36 H-C1 (136-463): red ≠ credenciales también aquí.
      _msgError(mensajeErrorCambioClave(e));
    }
  }

  /// Configura o cambia el PIN rápido (4 dígitos).
  Future<void> _configurarPin() async {
    // 1.28 (M5-A10/R1M5-7): el diálogo es un
    // StatefulWidget con dispose y devuelve la acción y
    // los PIN tecleados (antes: tres controladores
    // sueltos sin liberar en cada apertura).
    final res = await showDialog<
        ({String accion, String pin1, String pin2})>(
      context: context,
      builder: (_) => DialogoConfigurarPin(
        tienePin: _tienePin,
        // Y2 (D-01): con el guardado dañado, el diálogo
        // ofrece la reparación (crear uno nuevo o quitarlo)
        // sin exigir el PIN actual inverificable.
        pinDanado: _pinDanado,
        verificarActual: (pin) => _perfil.verificarPin(pin),
        quitarPinActual: () => _perfil.setPinHash(null),
      ),
    );
    if (res == null || !mounted) return;
    if (res.accion == 'quitar') {
      // A10-25·g: cadena envuelta y setState protegido con
      // mounted (esta rama no lo comprobaba): ante error se
      // recarga la configuración real desde disco.
      try {
        // PIN eliminado: actualizar estado y desactivar el bloqueo.
        await _perfil.setBloqueoMinutos(0);
        // v1.3.1: limpiar ciclos de bloqueo acumulados.
        await _perfil.reiniciarBloqueoPin();
      } catch (e) {
        await _trasFalloEscrituraAjustes(e, 'quitar_pin');
        return;
      }
      if (!mounted) return;
      setState(() {
        _tienePin = false;
        _pinDanado = false;
        _bloqueoMinutos = 0;
      });
      _msg('PIN eliminado');
      return;
    }
    if (res.accion != 'guardar') return;
    final p1 = res.pin1.trim();
    final p2 = res.pin2.trim();
    // Yunque 3 (K7-4): exactamente 4 dígitos (esPinValido);
    // int.tryParse dejaba pasar «+123»/«0x12», intecleables
    // en la pantalla de bloqueo.
    if (!PerfilService.esPinValido(p1)) {
      _msg('El PIN debe tener 4 dígitos');
      return;
    }
    if (p1 != p2) {
      _msg('Los PIN no coinciden');
      return;
    }
    // A10-25·g: la cadena de guardado del PIN va envuelta;
    // un fallo a mitad no anuncia «PIN configurado».
    try {
      final hash = await _perfil.hashPinNuevo(p1);
      await _perfil.setPinHash(hash);
      // v1.3.1: limpiar ciclos de bloqueo acumulados.
      await _perfil.reiniciarBloqueoPin();
    } catch (e) {
      await _trasFalloEscrituraAjustes(e, 'guardar_pin');
      return;
    }
    if (mounted) {
      setState(() {
        _tienePin = true;
        // Y2 (D-01): el PIN nuevo ya es un v2 sano.
        _pinDanado = false;
      });
      _msg('PIN configurado');
    }
  }

  String _bloqueoEtiqueta(int m) {
    if (m <= 0) return 'Nunca';
    if (m == 1) return 'Tras 1 minuto';
    return 'Tras $m minutos';
  }

  // ---------- Datos ----------

  /// Exportar respaldo de la BD (item 17: solo el dueño).
  /// 1.24 Bloque 5 (F1): fotos y comprobantes que aún viven
  /// SOLO como archivos de este teléfono (no viajan en el
  /// respaldo, que es solo la base).
  /// 1.24.1 (Argón G-02): el conteo usa los contadores de
  /// LocalDb — las fotos subidas NO se borran de fotos_cola al
  /// confirmarse: quedan 'completada' retenidas 7 días, y el
  /// conteo sin WHERE las contaba como pendientes (falso aviso
  /// que además se repetía tras «Sincronizar ahora»). Las ops
  /// pendientes NO se cuentan aquí a propósito: viven DENTRO
  /// de la base y sí viajan en el respaldo (en importar es al
  /// revés: ahí se pierde la base actual y sí cuentan).
  Future<(int, int)> _sinSubirRespaldo() async {
    final f = await LocalDb.instance.contarFotosSinSubir();
    final c = await LocalDb.instance.contarComprobantesSinSubir();
    return (f, c);
  }

  Future<void> _exportarRespaldo() async {
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede exportar el respaldo');
      return;
    }
    // Red exterior (autoauditoría del cierre 1.24): el conteo
    // y el diálogo van FUERA del try de la copia; un fallo ahí
    // no puede morir en silencio en el onTap.
    try {
      await _exportarRespaldoFlujo();
    } catch (e) {
      if (mounted) _msgError('No se pudo exportar: ${mensajeErrorAmable(e)}');
    }
  }

  Future<void> _exportarRespaldoFlujo() async {
    // 1.24 Bloque 5 (F1): aviso con el conteo EXACTO de lo que
    // el respaldo no incluye, con la salida de subirlo antes.
    var intentoSync = false;
    while (true) {
      final (fotos, comprobantes) = await _sinSubirRespaldo();
      if (fotos + comprobantes == 0 || !mounted) break;
      final partes = <String>[
        if (fotos > 0) '$fotos foto${fotos == 1 ? '' : 's'}',
        if (comprobantes > 0)
          '$comprobantes comprobante${comprobantes == 1 ? '' : 's'}',
      ];
      final accion = await showDialog<String>(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: 'El respaldo no incluye las fotos',
          iconoTitulo: IconosCasa.galeria,
          contenido: Text('En este teléfono quedan sin subir '
              '${partes.join(' y ')}. El respaldo guarda solo la '
              'base de datos: si lo restauras en otro teléfono, '
              'esas imágenes se pierden.\n\n'
              'Sincroniza primero para subirlas, o exporta '
              'igualmente el respaldo sin ellas.'),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'cancelar'),
                child: const Text('Cancelar')),
            if (!intentoSync)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'sincronizar'),
                  child: const Text('Sincronizar ahora')),
            // F2E-08 (ALTA): «Exportar igualmente» es la
            // acción de RIESGO del diálogo (respaldo que
            // puede creerse completo sin serlo): va
            // rellena y en el rol de error, nunca como un
            // tercer TextButton neutro entre Cancelar y
            // Sincronizar.
            FilledButton(
                onPressed: () => Navigator.pop(ctx, 'exportar'),
                style: FilledButton.styleFrom(
                    backgroundColor: AppColores.errorFondo,
                    foregroundColor: Colors.white),
                child: const Text('Exportar igualmente')),
          ],
        ),
      );
      if (accion == 'sincronizar') {
        intentoSync = true;
        _msg('Sincronizando…');
        await SyncEngine.instance.run(forzar: true);
        await ComprobantesService.instance.procesar();
        if (!mounted) return;
        continue;
      }
      if (accion != 'exportar') return;
      break;
    }
    // 1.24 Bloque 5 (F5): la copia se hace con el candado de
    // sync tomado — el mismo rigor que al importar — para que
    // ningún ciclo haga checkpoint a media copia. El candado
    // se suelta tras COPIAR; compartir (la hoja del sistema,
    // que puede tardar minutos) va fuera del candado.
    String? candado;
    for (var i = 0; i < 25 && candado == null; i++) {
      candado = await LocalDb.instance.adquirirSyncLock();
      if (candado == null) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    if (candado == null) {
      _msg('Hay una sincronización en curso. Espera a que '
          'termine y vuelve a exportar.');
      return;
    }
    // 1.28 (M1-A12/R2M1-F10): latido del candado durante el
    // volcado y la copia — el mismo hueco que en la copia
    // fría: sin renovar, a los 3 min el lock expiraba y otro
    // isolate podía hacer checkpoint a media copia. Si se
    // pierde, el respaldo NO se comparte.
    final ownerExport = candado;
    var candadoPerdido = false;
    // A10-31·g (SOL): el latido va SERIALIZADO por una
    // cadena y con bandera de cierre, como ya hace la
    // importación en este mismo archivo — antes los
    // latidos se solapaban y el finally liberaba el
    // candado sin esperar al latido en vuelo, que podía
    // renovar (resucitar) un candado ya liberado.
    var cerrandoCandado = false;
    Future<void> cadenaLatidoCandado = Future<void>.value();
    void renovarCandado() {
      cadenaLatidoCandado = cadenaLatidoCandado
          .catchError((Object _) {})
          .then((_) async {
        if (!cerrandoCandado &&
            !await LocalDb.instance.renovarSyncLock(ownerExport)) {
          candadoPerdido = true;
        }
      });
    }

    final latidoCandado = Timer.periodic(
        const Duration(seconds: 60), (_) => renovarCandado());
    // 1.23 AT-15: fecha de La Habana, no la del reloj crudo
    // del dispositivo (un teléfono fuera de zona fechaba el
    // respaldo con otro día).
    final fecha = hoyHabanaIso();
    String? destino;
    try {
      // Vaciar el WAL al archivo principal para una copia consistente.
      // v1.2.1: wal_checkpoint retorna una fila, usar rawQuery (no execute).
      // Lote 2 Argón (bloqueante): LEER la fila. Sin lectores activos
      // el volcado puede ser parcial (busy != 0 o log != checkpointed)
      // sin lanzar excepción: compartir esa copia sería compartir una
      // base truncada. En esta pila, un checkpoint bloqueado además
      // puede lanzar SQLITE_LOCKED, que ya cae en el catch de abajo.
      final db = await LocalDb.instance.db;
      final chk = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (chk.isEmpty) {
        _msgError('No se pudo exportar: no se pudo vaciar la base. '
            'Inténtalo de nuevo en un momento.');
        return;
      }
      final filaChk = chk.first;
      final busy = (filaChk['busy'] as num?)?.toInt() ?? 1;
      final log = (filaChk['log'] as num?)?.toInt() ?? -1;
      final checkpointed =
          (filaChk['checkpointed'] as num?)?.toInt() ?? -2;
      if (busy != 0 || log != checkpointed) {
        _msgError('No se pudo exportar: la base está en uso. '
            'Inténtalo de nuevo en un momento.');
        return;
      }
      final ruta = await LocalDb.instance.dbPath();
      final tmp = await getTemporaryDirectory();
      destino = '${tmp.path}/ironbody-respaldo-$fecha.db';
      await File(ruta).copy(destino);
      // 1.28 (M1-A12): si el candado se perdió durante la
      // copia, el archivo puede mezclar dos instantes: no se
      // comparte y se borra.
      if (candadoPerdido ||
          !await LocalDb.instance.renovarSyncLock(ownerExport)) {
        try {
          await File(destino).delete();
        } catch (_) {}
        _msgError('No se pudo exportar: la copia tardó demasiado '
            'y se perdió el candado de sincronización. '
            'Inténtalo de nuevo.');
        return;
      }
    } catch (e) {
      _msgError('No se pudo exportar: ${mensajeErrorAmable(e)}');
      return;
    } finally {
      // A10-31·g: con la bandera puesta el latido en vuelo
      // ya no renueva, y la cadena se espera ANTES de
      // liberar: ningún latido queda escribiendo tras la
      // liberación del candado.
      cerrandoCandado = true;
      latidoCandado.cancel();
      try {
        await cadenaLatidoCandado;
      } catch (_) {}
      try {
        await LocalDb.instance.liberarSyncLock(candado);
      } catch (_) {}
    }
    await Share.shareXFiles([XFile(destino)],
        text: 'Respaldo Iron Body Gym $fecha');
  }

  /// v1.2.9+46 (AppLog): exportar la bitácora local para diagnóstico.
  Future<void> _exportarBitacora() async {
    // Lote 2 Argón: defensa en profundidad (el botón ya era
    // solo-dueño, el método no).
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede exportar la bitácora');
      return;
    }
    try {
      _msg('Generando bitácora…');
      final (path, _) =
          await AppLog.exportar(versionApp: VersionApp.sello());
      await Share.shareXFiles([XFile(path)],
          text: 'Bitácora Iron Body Gym');
    } catch (e) {
      _msgError('No se pudo exportar la bitácora: ${mensajeErrorAmable(e)}');
    }
  }

  /// 1.21 (Argón 121B): exporta solo lo nuevo desde la última
  /// exportación confirmada. La marca avanza SOLO si el sistema
  /// confirma que el compartido salió (si Jc cancela el menú de
  /// compartir, las novedades quedan para el próximo intento).
  Future<void> _exportarNovedadesBitacora() async {
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede exportar la bitácora');
      return;
    }
    try {
      _msg('Generando novedades…');
      final (path, maxId) = await AppLog.exportar(
          soloNovedades: true, versionApp: VersionApp.sello());
      if (maxId == null) {
        _msg('No hay novedades desde la última exportación');
        return;
      }
      final res = await Share.shareXFiles([XFile(path)],
          text: 'Bitácora Iron Body Gym (novedades)');
      if (res.status == ShareResultStatus.success) {
        await AppLog.confirmarMarcaExportada(maxId);
      } else if (mounted) {
        _msg('Compartición cancelada: no se envió nada y '
            'la bitácora sigue completa en el teléfono.',
            significado: SignificadoChip.alerta);
      }
    } catch (e) {
      _msgError('No se pudo exportar la bitácora: ${mensajeErrorAmable(e)}');
    }
  }

  /// 1.21: el flujo de Jc en un toque — exporta la bitácora
  /// completa, la comparte y la reinicia (la fila semilla guarda
  /// el resumen de lo borrado).
  Future<void> _exportarYReiniciarBitacora() async {
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede reiniciar la bitácora');
      return;
    }
    final ok = await DialogoApp.confirmar(context,
        titulo: '¿Exportar y reiniciar la bitácora?',
        mensaje:
            'Se genera el archivo completo, se comparte y el '
            'registro empieza de cero. Lo borrado queda resumido '
            'en la primera línea de la bitácora nueva.',
        aceptar: 'Exportar y reiniciar',
        icono: Icons.restart_alt_rounded);
    if (!ok || !mounted) return;
    try {
      // El sello de versión va síncrono (VersionApp.sello):
      // esperar la lectura de plataforma aquí dejaba la
      // exportación — y con ella el reinicio G#29 — sin
      // completar cuando la plataforma no respondía
      // (integración E1, misma familia que el diario sync).
      final (path, _) =
          await AppLog.exportar(versionApp: VersionApp.sello());
      final res = await Share.shareXFiles([XFile(path)],
          text: 'Bitácora Iron Body Gym');
      // G#29 (Hy4): el reinicio solo corre si la
      // compartición se COMPLETÓ — antes se borraba la
      // bitácora aunque el dueño cancelara el compartir
      // (la exportación se perdía y el registro también).
      // La hermana de novedades ya exigía el éxito.
      if (res.status != ShareResultStatus.success) {
        if (mounted) {
          _msg(
              'Compartición cancelada: no se envió nada y '
              'la bitácora sigue completa en el teléfono.',
              significado: SignificadoChip.alerta);
        }
        return;
      }
      final r = await AppLog.reiniciar();
      if (mounted) {
        _msg('Bitácora reiniciada: se borraron '
            '${r['total']} registros');
      }
    } catch (e) {
      _msgError('No se pudo completar: ${mensajeErrorAmable(e)}');
    }
  }

  /// 1.21: reinicio a secas, con DOBLE confirmación (sin el
  /// archivo, lo borrado no se puede recuperar; el resumen por
  /// nivel queda en la fila semilla).
  Future<void> _reiniciarBitacora() async {
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede reiniciar la bitácora');
      return;
    }
    final ok1 = await DialogoApp.confirmar(context,
        titulo: '¿Reiniciar la bitácora sin exportar?',
        mensaje:
            'Se borra todo el registro actual y se empieza de '
            'cero. Sin el archivo exportado no se puede revisar '
            'después.',
        aceptar: 'Continuar',
        peligro: true,
        icono: Icons.delete_sweep_rounded);
    if (!ok1 || !mounted) return;
    final ok2 = await DialogoApp.confirmar(context,
        titulo: '¿Seguro? Es irreversible',
        mensaje:
            'El resumen de lo borrado (cuántos por nivel y de qué '
            'fechas) quedará en la primera línea de la bitácora '
            'nueva, pero el detalle se pierde.',
        aceptar: 'Reiniciar',
        peligro: true,
        icono: Icons.warning_amber_rounded);
    if (!ok2 || !mounted) return;
    try {
      final r = await AppLog.reiniciar();
      if (mounted) {
        _msg('Bitácora reiniciada: se borraron '
            '${r['total']} registros');
      }
    } catch (e) {
      _msgError('No se pudo reiniciar: ${mensajeErrorAmable(e)}');
    }
  }

  /// 1.47 (G147-08, AJ-04): la hoja de la bitácora — las
  /// cuatro operaciones sobre el mismo registro, cada una
  /// con su explicación, tras la única fila «Bitácora» de
  /// Diagnóstico (antes ocupaban cuatro filas permanentes
  /// para una herramienta de uso raro). Cada acción cierra
  /// la hoja y corre por el cauce de siempre
  /// (_conOperacionDatos con la clave 'bitacora').
  Future<void> _abrirHojaBitacora() async {
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede usar la bitácora');
      return;
    }
    final accion = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                  AppEspacio.lg, AppEspacio.lg, AppEspacio.lg, 0),
              child: Text('Bitácora', style: AppTexto.subtitulo),
            ),
            ListTile(
              leading: const Icon(Icons.file_download_rounded),
              title: const Text('Exportar bitácora'),
              subtitle: const Text(
                  'Genera un archivo con el registro completo de la app'),
              onTap: () => Navigator.pop(ctx, 'completa'),
            ),
            ListTile(
              leading: const Icon(Icons.mark_email_unread_rounded),
              title: const Text('Exportar novedades de la bitácora'),
              subtitle: const Text(
                  'Solo lo nuevo desde la última exportación'),
              onTap: () => Navigator.pop(ctx, 'novedades'),
            ),
            ListTile(
              leading: const Icon(Icons.archive_rounded),
              title: const Text('Exportar y reiniciar bitácora'),
              subtitle: const Text(
                  'Comparte el archivo completo y empieza de cero'),
              onTap: () => Navigator.pop(ctx, 'exportar_reiniciar'),
            ),
            ListTile(
              // F2E-08: el peligro se señala YA en la hoja,
              // no solo en el subtítulo «(irreversible)»
              // ni recién en la confirmación.
              leading: Icon(Icons.delete_sweep_rounded,
                  color: AppColores.errorTexto(ctx)),
              title: Text('Reiniciar bitácora',
                  style: AppTexto.cuerpo.copyWith(
                      color: AppColores.errorTexto(ctx),
                      fontWeight: FontWeight.w600)),
              subtitle: const Text(
                  'Borra el registro sin exportar (irreversible)'),
              onTap: () => Navigator.pop(ctx, 'reiniciar'),
            ),
            const SizedBox(height: AppEspacio.sm),
          ],
        ),
      ),
    );
    if (!mounted || accion == null || _datosOcupado) return;
    switch (accion) {
      case 'completa':
        await _conOperacionDatos('bitacora', _exportarBitacora);
      case 'novedades':
        await _conOperacionDatos(
            'bitacora', _exportarNovedadesBitacora);
      case 'exportar_reiniciar':
        await _conOperacionDatos(
            'bitacora', _exportarYReiniciarBitacora);
      case 'reiniciar':
        await _conOperacionDatos('bitacora', _reiniciarBitacora);
    }
  }

  /// Importar respaldo de la BD (regla de Jc, decisión
  /// 2026-11-04): importar lo puede cualquier staff con sesión
  /// (dueño y entrenadores); solo EXPORTAR es exclusivo del
  /// dueño. Historia del riesgo: fue SOLO DUEÑO desde lote 2
  /// Argón porque importar reemplaza la base viva del teléfono
  /// y destruye la cola pendiente de subir. La reapertura lleva
  /// salvaguarda: antes de reemplazar, si hay material sin
  /// subir (ops vivas, comprobantes, fotos en cola), una
  /// advertencia fuerte con los conteos exige confirmar con
  /// «Importar igualmente» (ver importar_respaldo.dart).
  /// Importación segura por etapas: el archivo se valida ANTES de tocar

  /// A10-30·g (1.50): los dos sellos tras importar — la marca
  /// de candado no fiable y la limpieza de sellos de sync del
  /// teléfono origen. Devuelve false si ALGÚN paso falló (con
  /// su error en bitácora): la base NO se da por sincronizada
  /// y quien llama lo muestra y ofrece reintentar.
  Future<bool> _aplicarCandadoYLimpiezaSellos() async {
    var ok = true;
    try {
      await LocalDb.instance.setMeta(kMetaCandadoTrasImportar, '1');
      unawaited(AccesoBloqueoService.instance.reevaluar());
    } catch (e) {
      ok = false;
      AppLog.error('ajustes', 'importar_candado_fallo', d: '$e');
    }
    try {
      await LocalDb.instance.limpiarSellosSyncEnMeta();
    } catch (e) {
      ok = false;
      AppLog.error('ajustes', 'importar_limpieza_sellos_fallo', d: '$e');
    }
    return ok;
  }
  /// la base actual, y se guarda una copia de recuperación por si falla.
  Future<void> _importarRespaldo() async {
    if (!puedeImportarRespaldo(haySesionStaff: _auth.userId != null)) {
      _msg('Inicia sesión para importar un respaldo');
      return;
    }
    // v1.2.1: pickFiles dentro del try para mostrar error si falla
    // (antes la excepción quedaba sin capturar y parecía "no hacer nada").
    // Gemini-2: FileType.any en vez de custom (en Android 13/14 los .db
    // aparecen deshabilitados con FileType.custom).
    String? ruta;
    var sinRuta = false;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.any,
        dialogTitle: 'Elige el archivo de respaldo (.db)',
      );
      // A10-27·g (SOL): cancelar el selector (res == null)
      // sigue siendo silencioso; elegir un archivo cuyo
      // proveedor no entrega ruta (nube) NO es cancelar:
      // se avisa, porque antes ambos caían en el mismo
      // retorno mudo y parecía que la app no hacía nada.
      if (res == null) return;
      ruta = res.files.single.path;
      sinRuta = ruta == null;
    } catch (e) {
      if (mounted) _msgError('No se pudo abrir el selector: ${mensajeErrorAmable(e)}');
      return;
    }
    if (sinRuta) {
      if (mounted) {
        _msgError('Ese archivo no se pudo leer desde su proveedor. '
            'Descárgalo primero al almacenamiento del teléfono '
            'y elígelo desde ahí.');
      }
      return;
    }
    if (ruta == null || !mounted) return;
    if (!ruta.toLowerCase().endsWith('.db')) {
      _msg('El archivo debe tener extensión .db');
      return;
    }
    // 1.23 (cierre F-7): salvaguarda de material sin subir.
    // Importar reemplaza la base viva: lo que aún no subió se
    // pierde para siempre. Con material pendiente — o con el
    // conteo indeterminado — la confirmación ES la advertencia
    // fuerte con los conteos («Importar igualmente»); sin
    // material confirmado, la confirmación de siempre.
    final conteoImp = await conteoSinSubirParaImportar();
    if (!mounted) return;
    final avisoImp = textoAdvertenciaImportacion(conteoImp);
    if (avisoImp != null) {
      final okAviso = await DialogoApp.confirmar(
        context,
        titulo: 'Material sin subir en este teléfono',
        mensaje: avisoImp,
        aceptar: 'Importar igualmente',
        peligro: true,
        icono: Icons.warning_amber_rounded,
      );
      if (okAviso != true || !mounted) return;
    } else {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Importar respaldo',
        mensaje: 'Se reemplazarán todos los datos de este teléfono con el '
            'respaldo elegido. ¿Continuar?',
        aceptar: 'Importar',
        peligro: true,
        icono: Icons.cloud_download_rounded,
      );
      if (ok != true || !mounted) return;
    }
    _msg('Validando respaldo…');
    // A10-30·g: desenlace del candado + limpieza de sellos
    // tras importar (ámbito de toda la función: el éxito lo
    // comprueba al final).
    var candadoSellosOk = true;
    try {
      final tmp = await getTemporaryDirectory();
      final tmpPath = '${tmp.path}/respaldo-a-validar.db';
      final tmpFile = File(tmpPath);
      if (await tmpFile.exists()) await tmpFile.delete();
      await File(ruta).copy(tmpPath);
      // 1. Validar integridad SQLite del archivo elegido.
      final testDb = await openDatabase(tmpPath, readOnly: true);
      try {
        final integ = await testDb.rawQuery('PRAGMA integrity_check');
        final integOk = integ.isNotEmpty &&
            '${integ.first.values.first}'.toLowerCase() == 'ok';
        if (!integOk) throw 'el archivo está dañado';
        // 2. Verificar que trae las tablas de la app.
        final tablas = await testDb.rawQuery(
            "SELECT name FROM sqlite_master WHERE type='table'");
        final nombres = tablas.map((t) => '${t['name']}').toSet();
        const requeridas = {
          'clientes',
          'pagos',
          'pagos_diarios',
          'gastos',
          'ops_queue',
          'meta'
        };
        // v1.3.1: fotos_cola es la tabla actual (fotos_pendientes es obsoleta).
        final tieneFotos = nombres.contains('fotos_cola') ||
            nombres.contains('fotos_pendientes');
        final faltan = requeridas.difference(nombres);
        if (faltan.isNotEmpty || !tieneFotos) {
          throw 'no es un respaldo válido (faltan: ${faltan.join(', ')})';
        }
        // 3. 1.24 Bloque 5 (F2): un respaldo de una versión MÁS
        // NUEVA que la app NO puede entrar — una app vieja no
        // migra sobre un esquema que no conoce y sqflite
        // reescribiría user_version a su número menor, dejando
        // el contador mintiendo y la puerta abierta a una
        // doble migración al actualizar. El sentido contrario
        // (respaldo viejo en app nueva) es la restauración
        // prevista y sigue permitido.
        final verRes = await testDb.rawQuery('PRAGMA user_version');
        final verRespaldo = verRes.isEmpty
            ? 0
            : (verRes.first.values.first as num?)?.toInt() ?? 0;
        if (verRespaldo > LocalDb.versionActual) {
          throw 'el respaldo es de una versión más nueva de la '
              'app (base v$verRespaldo; esta app usa '
              'v${LocalDb.versionActual}). Actualiza la app '
              'antes de importarlo';
        }
      } finally {
        await testDb.close();
      }
      // 1.23 (sello de importación, con el delta del panel):
      // la exclusión cubre TODO el intercambio, no un chequeo
      // previo. (a) La barrera de mantenimiento — un archivo
      // FUERA de la base, porque el candado de sync vive en la
      // meta de la propia base y muere al cerrarla — bloquea
      // ciclos nuevos en TODOS los isolates (SyncEngine la
      // lee en _conLock; el FGS se detiene al verla). (b) Se
      // detiene el FGS (tiene la misma base abierta en su
      // isolate). (c) Se espera a que el ciclo en curso, si
      // lo hay, suelte el candado, y el candado adquirido se
      // SOSTIENE hasta reabrir la base nueva.
      // 1.50 (A2-25·B): fail-closed SOLO aquí — si la
      // barrera no se pudo activar, la importación no
      // sigue: sin barrera, la sync podría escribir sobre
      // la base que se está reemplazando. Se avisa y se
      // puede reintentar; el resto de la app sigue usable.
      if (!await LocalDb.instance.iniciarMantenimientoEstricto()) {
        AppLog.error('ajustes', 'importar_barrera_fallo',
            d: 'iniciarMantenimientoEstricto devolvió false');
        _msg('No se pudo activar la barrera de seguridad '
            'de la importación. Espera unos segundos y '
            'vuelve a importar.');
        return;
      }
      // Latido de la barrera (delta 2 del panel): la marca
      // caduca a los 15 min para no bloquear tras una muerte
      // del proceso, pero una importación VIVA la renueva
      // cada 5 min — 15 min significan «proceso muerto», no
      // «importación lenta en un teléfono degradado».
      // Delta 3: las renovaciones van SERIALIZADAS por una
      // cadena y con bandera de cierre: un latido ya en vuelo
      // cuando la importación termina no puede recrear la
      // marca después de borrarla (carrera Timer/finally).
      // Invariante: UNA sola importación por base — el flujo
      // es modal, de un solo hilo de UI (selector + confirmación
      // + esta función), así que la marca tiene un único dueño.
      var cerrandoMantenimiento = false;
      Future<void> cadenaLatido = Future<void>.value();
      void renovarMantenimiento() {
        // La cadena se recupera de errores: un latido fallido
        // no envenena los siguientes ni el cierre.
        cadenaLatido = cadenaLatido
            .catchError((Object _) {})
            .then((_) async {
          if (!cerrandoMantenimiento) {
            try {
              await LocalDb.instance.iniciarMantenimiento();
            } catch (_) {}
          }
        });
      }

      final latidoMantenimiento = Timer.periodic(
          const Duration(minutes: 5), (_) => renovarMantenimiento());
      try {
        // F1E-19: la parada del FGS es VERIFICABLE — si no
        // se pudo detener, la importación NO sigue: el
        // servicio tiene la misma base abierta en su
        // isolate y reemplazar el archivo bajo él es la
        // ventana que esta parada existe para cerrar.
        final fgsParado = await detenerSubidaFotosForeground();
        if (!fgsParado) {
          _msg('No se pudo detener la subida en segundo '
              'plano. Espera unos segundos y vuelve a '
              'importar.');
          return;
        }
        String? candado;
        for (var i = 0; i < 25 && candado == null; i++) {
          candado = await LocalDb.instance.adquirirSyncLock();
          if (candado == null) {
            await Future<void>.delayed(
                const Duration(milliseconds: 600));
          }
        }
        if (candado == null) {
          _msg('Hay una sincronización en curso. Espera a que '
              'termine y vuelve a importar.');
          return;
        }
        try {
          // 3. Copia de recuperación de la base actual.
          await LocalDb.instance.close();
      final destino = await LocalDb.instance.dbPath();
      // Yunque B (YB-TRA-02): la copia de recuperación vive
      // JUNTO a la base (directorio duradero), no en el
      // temporal que el sistema puede barrer.
      final rollback = File('$destino.antes-de-importar.db');
      if (await rollback.exists()) await rollback.delete();
      final actual = File(destino);
      if (await actual.exists()) await actual.copy(rollback.path);
      // 4. Limpiar WAL/SHM remanentes y copiar el respaldo validado.
      for (final suf in ['-wal', '-shm']) {
        final f = File('$destino$suf');
        if (await f.exists()) await f.delete();
      }
      // Yunque B (YB-TRA-02): NUNCA copiar directamente
      // sobre la base viva — una muerte del proceso a mitad
      // de copia la dejaba truncada «como buena» y nadie lo
      // comprobaba al arrancar. La copia va a un temporal EN
      // EL MISMO directorio, se le pasa integrity_check y
      // solo entonces se RENOMBRA sobre el destino (rename
      // atómico en el mismo sistema de archivos): si el
      // proceso muere copiando, la base viva queda intacta.
      final tmpDestino = File('$destino.importando');
      if (await tmpDestino.exists()) await tmpDestino.delete();
      await File(tmpPath).copy(tmpDestino.path);
      final chkDb = await openDatabase(tmpDestino.path, readOnly: true);
      try {
        final integ = await chkDb.rawQuery('PRAGMA integrity_check');
        final integOk = integ.isNotEmpty &&
            '${integ.first.values.first}'.toLowerCase() == 'ok';
        if (!integOk) {
          throw 'la copia del respaldo quedó dañada al '
              'escribirla; la base actual no se tocó';
        }
      } finally {
        await chkDb.close();
      }
      await tmpDestino.rename(destino);
      // A10-28·g (SOL): tras el rename la base importada YA
      // es la viva. Borrar el temporal es limpieza: si
      // falla, no puede saltar al catch externo y anunciar
      // «No se pudo importar» — inducía a reimportar sobre
      // datos ya buenos, pisando cobros posteriores.
      try {
        await tmpFile.delete();
      } catch (e) {
        AppLog.error('ajustes', 'importar_borrar_temporal_fallo', d: '$e');
      }
      // 5. Reabrir: si la nueva base no abre, restaurar la anterior.
      try {
        await LocalDb.instance.db;
      } catch (_) {
        await LocalDb.instance.close();
        // A10-29·g (SOL): la restauración usa el MISMO
        // camino atómico que la importación (temporal en el
        // mismo directorio + rename), no el copy directo
        // sobre el destino que YB-TRA-02 prohibió — un copy
        // cortado dejaba el destino truncado. Y el mensaje
        // de «se restauró» solo se dice si la copia existía
        // y la restauración terminó: antes era incondicional.
        var restaurada = false;
        if (await rollback.exists()) {
          for (final suf in ['-wal', '-shm']) {
            final f = File('$destino$suf');
            if (await f.exists()) await f.delete();
          }
          final tmpRestaurar = File('$destino.restaurando');
          if (await tmpRestaurar.exists()) await tmpRestaurar.delete();
          await rollback.copy(tmpRestaurar.path);
          await tmpRestaurar.rename(destino);
          await LocalDb.instance.db;
          restaurada = true;
        }
        throw restaurada
            ? 'el respaldo no se pudo abrir; se restauró la base anterior'
            : 'el respaldo no se pudo abrir y no había copia '
                'de recuperación que restaurar';
      }
      // Yunque B (YB-TRA-10): la base importada trae el
      // espejo del candado TAL COMO estaba al hacerse la
      // copia: un bloqueo dictado después no está en él y el
      // candado se evalúa solo contra ese espejo. Se marca
      // como NO fiable hasta el primer pull que refresque
      // acceso_bloqueos (la marca la levanta el motor de
      // sync); mientras tanto la raíz lo avisa. El PIN no se
      // afecta: vive fuera de la BD.
      // A10-30·g: el candado y la limpieza de sellos van por
      // la vía compartida que REGISTRA el fallo; el desenlace
      // se comprueba antes de dar la importación por buena.
      candadoSellosOk = await _aplicarCandadoYLimpiezaSellos();
      // 1.32 (O2F2S, F-24 ampliación iv): la base importada
      // trae en su meta los SELLOS de sync del teléfono que
      // hizo el respaldo (last_sync_ok, server_seq y la
      // calibración de hora contra el servidor): sin
      // borrarlos, este teléfono pintaría «al día» sobre un
      // espejo que él jamás bajó — el sello falso de la
      // incidencia Duany por la puerta de la importación.
      // Puerta única: la misma limpieza que usa la purga
      // de datos sensibles.
        } finally {
          // El candado vivía en la base VIEJA (ya reemplazada):
          // liberarlo escribe sobre la base reabierta y limpia
          // la meta que el respaldo trajera.
          try {
            await LocalDb.instance.liberarSyncLock(candado);
          } catch (_) {}
        }
      } finally {
        cerrandoMantenimiento = true;
        latidoMantenimiento.cancel();
        // Esperar al último latido en vuelo ANTES de borrar:
        // con la bandera puesta ya no escribe, y la cadena
        // garantiza que ninguna escritura queda a medias. El
        // borrado va en su propio finally: ocurre SIEMPRE,
        // aunque la cadena cerrara con error.
        try {
          await cadenaLatido;
        } finally {
          // A10-28·g (SOL): finMantenimiento también es
          // limpieza posterior al intercambio: su fallo no
          // convierte una importación ya aplicada en un
          // «No se pudo importar».
          try {
            await LocalDb.instance.finMantenimiento();
          } catch (e) {
            AppLog.error('ajustes', 'importar_fin_mantenimiento_fallo',
                d: '$e');
          }
        }
      }
      if (!mounted) return;
      // 1.36 H-B3 (136-844): tras importar se RECARGA la
      // pantalla desde la base nueva (los valores que se
      // ven ya son los importados) antes de ofrecer el
      // reinicio de la app.
      _cargar();
      // A10-30·g: si el candado o la limpieza de sellos
      // fallaron, la base NO se da por sincronizada: se dice,
      // y se ofrece reintentar el paso antes del «importado».
      if (!candadoSellosOk) {
        final reintentar = await DialogoApp.confirmar(
          context,
          titulo: 'Un paso de la importación falló',
          mensaje: 'La base se importó, pero no se pudo '
              'completar el paso de seguridad (marcar el '
              'candado y limpiar los sellos del teléfono de '
              'origen). Sin ese paso la app podría mostrarse '
              '«al día» sin estarlo. Puedes reintentarlo ahora.',
          aceptar: 'Reintentar',
          cancelar: 'Ahora no',
          icono: Icons.sync_problem_rounded,
        );
        if (reintentar == true) {
          candadoSellosOk = await _aplicarCandadoYLimpiezaSellos();
        }
        if (!candadoSellosOk) {
          _msgError('La importación quedó incompleta: el paso '
              'de seguridad no se pudo completar. Vuelve a '
              'importar o sincroniza antes de fiarte del estado.');
          return;
        }
        if (!mounted) return;
      }
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => DialogoApp(
          titulo: 'Respaldo importado',
          iconoTitulo: Icons.check_circle_rounded,
          contenido: const Text(
              // F2E-08: la verdad — _cargar() ya aplicó
              // los valores en ESTA pantalla; el reinicio
              // es para que el resto de la app los tome, y
              // no se ofrece un botón de reinicio que la
              // app no tiene.
              'Los datos importados ya se ven en esta '
              'pantalla. Cierra y vuelve a abrir la app '
              'para que el resto de pantallas los tome.'),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Entendido')),
          ],
        ),
      );
    } catch (e) {
      if (mounted) _msgError('No se pudo importar: ${mensajeErrorAmable(e)}');
    }
  }

  String _fmtTamano(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    // F2E-12: también GB (antes todo lo grande se quedaba
    // en MB de tres cifras).
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  /// A10-32·g (1.50): el tamaño de un directorio con su
  /// completitud — si el listado o algún length() falla a
  /// mitad, lo sumado es PARCIAL y se dice, no se presenta
  /// como total exacto (antes el catch devolvía 0 y un fallo
  /// parcial se pintaba como «Total»).
  Future<({int bytes, bool completo})> _tamanoDir(Directory d) async {
    // A10-05·g: los length() van en paralelo por lotes —
    // antes se esperaba archivo a archivo.
    var completo = true;
    var total = 0;
    try {
      final archivos = <File>[];
      await for (final e in d.list(recursive: true)) {
        if (e is File) archivos.add(e);
      }
      for (var i = 0; i < archivos.length; i += 32) {
        final lote = archivos.sublist(
            i, i + 32 > archivos.length ? archivos.length : i + 32);
        final tamanos = await Future.wait([
          for (final f in lote)
            f.length().then((v) => v, onError: (_) {
                  completo = false;
                  return 0;
                }),
        ]);
        for (final v in tamanos) {
          total += v;
        }
      }
    } catch (_) {
      completo = false;
    }
    return (bytes: total, completo: completo);
  }

  /// Espacio usado por la BD y las fotos (item 18).
  Future<void> _verEspacio() async {
    try {
      final dbRuta = await LocalDb.instance.dbPath();
      final dbBytes = await File(dbRuta).length();
      final docs = await getApplicationDocumentsDirectory();
      // A10-05·g: los dos directorios se miden a la vez.
      final tamanos = await Future.wait([
        _tamanoDir(Directory('${docs.path}/fotos_cache')),
        // v1.3.1: incluir cola de subida (fotos/ con 3 variantes por foto).
        _tamanoDir(Directory('${docs.path}/fotos')),
      ]);
      final fotosBytes = tamanos[0].bytes;
      final colaBytes = tamanos[1].bytes;
      // A10-32·g: si alguna medición quedó incompleta, el
      // total se presenta como PARCIAL, nunca como exacto.
      final completo = tamanos[0].completo && tamanos[1].completo;
      final total = dbBytes + fotosBytes + colaBytes;
      if (!mounted) return;
      // F2E-12: el resumen de la fila es una frase
      // construida para eso («Total: X»), no el `.last`
      // de un texto ajeno; y el detalle omite los
      // componentes en cero y explica la cola en llano.
      setState(() {
        _espacioTexto = completo
            ? 'Total: ${_fmtTamano(total)}'
            : 'Total parcial: ${_fmtTamano(total)} (cálculo incompleto)';
      });
      await showDialog(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: 'Espacio usado',
          iconoTitulo: Icons.storage_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (dbBytes > 0)
                Text('Base de datos: ${_fmtTamano(dbBytes)}'),
              if (fotosBytes > 0)
                Text('Fotos: ${_fmtTamano(fotosBytes)}'),
              if (colaBytes > 0)
                Text('Fotos aún por subir: '
                    '${_fmtTamano(colaBytes)}'),
              const SizedBox(height: AppEspacio.sm),
              Text(
                  completo
                      ? 'Total: ${_fmtTamano(total)}'
                      : 'Total parcial: ${_fmtTamano(total)} '
                          '(cálculo incompleto)',
                  style: AppTexto.cuerpo.copyWith(
                      fontWeight: FontWeight.w700)),
            ],
          ),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cerrar')),
          ],
        ),
      );
    } catch (e) {
      _msgError('No se pudo calcular: ${mensajeErrorAmable(e)}');
    }
  }

  /// Limpiar caché de fotos (item 19).
  Future<void> _limpiarCache() async {
    // Lote 2 Argón: solo dueño (antes cualquier rol podía borrar la
    // caché y purgar subidas fallidas de más de 7 días).
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede limpiar la caché');
      return;
    }
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Limpiar caché de fotos',
      mensaje: 'Se borrarán las fotos guardadas en el teléfono. '
          'Se descargarán de nuevo al sincronizar.',
      aceptar: 'Limpiar',
      icono: Icons.cleaning_services_rounded,
    );
    if (ok != true) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/fotos_cache');
      if (await dir.exists()) {
        await for (final e in dir.list()) {
          await e.delete(recursive: true);
        }
      }
      // v1.3.1: limpiar también huérfanos de la cola de subida.
      await FotosColaService.instance.limpiarHuerfanos();
      _msg('Caché de fotos limpiado');
    } catch (e) {
      _msgError('No se pudo limpiar: ${mensajeErrorAmable(e)}');
    }
  }

  /// v1.2.2: Resincroniza fotos de clientes o suplementos.
  Future<void> _resincronizarFotos(String tipo) async {
    // Lote 2 Argón: defensa en profundidad (el botón ya era
    // solo-dueño, el método no).
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede resincronizar fotos');
      return;
    }
    final titulo = tipo == 'clientes'
        ? 'Resincronizar fotos de clientes'
        : 'Resincronizar fotos de suplementos';
    final ok = await DialogoApp.confirmar(
      context,
      titulo: titulo,
      mensaje: 'Se volverán a subir las fotos guardadas en este teléfono '
          '(también las que ya se subieron), reemplazando la copia del '
          'servidor. Úsalo si alguna foto no se ve bien en otros móviles.',
      aceptar: 'Resincronizar',
      icono: Icons.sync_rounded,
    );
    if (ok != true) return;
    try {
      final n = await LocalDb.instance.reencolarFotos(tipo: tipo);
      if (!mounted) return;
      if (n > 0) {
        // F3B-27: una subida en curso EXIGE seguimiento —
        // no va en un snack que se borra solo: queda en
        // la tarjeta persistente de la sección Datos.
        setState(() => _resyncEnSeguimiento = (tipo: tipo, n: n));
      } else {
        _msg('No hay fotos de este tipo guardadas en este '
            'teléfono.');
      }
      if (n > 0) {
        // A10-35·g (1.50): run() se ESPERA con try/catch/
        // finally y guarda mounted — antes iba sin await ni
        // catch: un fallo quedaba sin registrar y la tarjeta
        // de seguimiento nunca se cerraba en la sesión. La
        // tarjeta se cierra en finally; el error se registra
        // y se muestra breve.
        try {
          await SyncEngine.instance.run();
        } catch (e) {
          AppLog.error('ajustes', 'resync_fotos_run_fallo', d: '$e');
          if (mounted) {
            _msgError('La resincronización de fotos falló. '
                'Quedó registrado; inténtalo de nuevo.');
          }
        } finally {
          if (mounted) {
            setState(() => _resyncEnSeguimiento = null);
          } else {
            _resyncEnSeguimiento = null;
          }
        }
      }
    } catch (e) {
      if (!mounted) return;
      _msgError('No se pudo resincronizar: ${mensajeErrorAmable(e)}');
    }
  }

  // ---------- Acerca de ----------

  /// Reportar problema por WhatsApp (item 22).
  Future<void> _reportarWhatsApp() async {
    try {
      final pendientes =
          await LocalDb.instance.countPendingOps();
      final versionInstalada = await VersionApp.leer();
      final texto = 'Hola, tengo un problema con la app Iron Body Gestión:\n\n'
          '• Versión: $versionInstalada\n'
          '• Usuario: ${_auth.username}\n'
          '• Pendientes por subir: $pendientes\n'
          '• Fecha: ${isoHabana(ahoraHabana()).substring(0, 16)}\n\n'
          'Descripción del problema:\n';
      final url = Uri.parse(
          'https://wa.me/5358191577?text=${Uri.encodeComponent(texto)}');
      final ok = await launchUrl(url,
          mode: LaunchMode.externalApplication);
      if (!ok) _msgError('No se pudo abrir WhatsApp');
    } catch (_) {
      _msgError('No se pudo abrir WhatsApp');
    }
  }

  /// Restablecer ajustes (item 24).
  Future<void> _restablecer() async {
    // Lote 2 Argón: solo dueño (antes cualquier rol podía devolver
    // los ajustes a sus valores por defecto).
    if (!_auth.isOwner) {
      _msg('Solo el dueño puede restablecer los ajustes');
      return;
    }
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Restablecer ajustes',
      mensaje: 'Se devolverán todos los ajustes a sus valores por defecto. '
          'No se borran tus datos ni tu PIN.',
      aceptar: 'Restablecer',
      icono: Icons.restart_alt_rounded,
    );
    if (ok != true) return;
    // A10-25·g: la cadena de restablecer va envuelta — un
    // fallo parcial recarga y muestra la configuración real.
    try {
      await _perfil.resetAjustes();
      await ThemeController.setTema('sistema');
      await ThemeController.setFontScale(1.0);
      // v1.3.1: resetear alto contraste.
      await ThemeController.setAltoContraste(false);
    // Yunque 3 (K7-3): el Modo Sol también vuelve a su
    // defecto (apagado), por su vía propia — resetAjustes
    // borra la clave, pero el notificador manda en sesión.
    await ThemeController.setModoSol(false);
    // ARG136-10: Reducir movimiento igual — clave borrada
    // en resetAjustes y notificador resincronizado aquí.
      await ThemeController.setReducirMovimiento(false);
    } catch (e) {
      await _trasFalloEscrituraAjustes(e, 'restablecer');
      return;
    }
    _cargar();
    _msg('Ajustes restablecidos');
  }

  // ---------- UI ----------

  // 1.40 (ADJ-SISG-10): los grupos de Ajustes van en
  // Tarjeta con EncabezadoSeccion — el mismo dialecto
  // de admin_secciones (DG-13: Panel y Ajustes dejan de
  // hablar dos dialectos; antes el grupo era un rótulo
  // suelto y las filas caían directas en la lista). La
  // visibilidad por búsqueda sigue mandando (1.25 T113):
  // sin coincidencia en la sección, el grupo no nace.
  Widget _grupo(String titulo, List<Widget> hijos, {Key? clave}) {
    if (!seccionVisibleAjustes(titulo, _busquedaAjustes,
        esDueno: _auth.isOwner)) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: clave,
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        // El ritmo vertical de apertura lo pone
        // EncabezadoSeccion (24 antes / 8 después); la
        // tarjeta aporta laterales y cierre inferior.
        padding: const EdgeInsets.fromLTRB(
            AppEspacio.lg, 0, AppEspacio.lg, AppEspacio.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EncabezadoSeccion(titulo: titulo),
            ...hijos,
          ],
        ),
      ),
    );
  }

  Widget _opcion({
    required IconData icono,
    required String titulo,
    String? subtitulo,
    Widget? trailing,
    VoidCallback? onTap,
    Color? colorTitulo,
    // F2E-05: las filas-dato (Usuario, Rol, Versión) se
    // distinguen en la propia fila: icono atenuado y sin
    // chevron, frente a las filas-acción.
    bool esDato = false,
    // F2E-06: los estados que exigen acción llevan señal
    // propia en la fila (icono de aviso en el trailing y
    // subtítulo en color de alerta), no solo un subtítulo.
    bool aviso = false,
  }) {
    // 1.25 T113: filtro del buscador de ajustes.
    if (!coincideBusquedaAjuste(titulo, _busquedaAjustes)) {
      return const SizedBox.shrink();
    }
    return ListTile(
      leading: Icon(icono,
          size: 24,
          color: esDato
              ? AppColores.textoSecundario(context)
              : null),
      // 1.36 H-B3 (136-843): el título sale de AppTexto,
      // no de un TextStyle ad hoc.
      title: Text(titulo,
          style: AppTexto.cuerpo.copyWith(
              color: colorTitulo,
              fontWeight: colorTitulo != null
                  ? FontWeight.bold
                  : null)),
      subtitle: subtitulo != null
          ? Text(subtitulo,
              style: aviso
                  ? AppTexto.metadato.copyWith(
                      color: AppColores.alertaOscuro)
                  : AppTexto.metadato)
          : null,
      trailing: trailing ??
          (aviso
              ? Icon(Icons.warning_amber_rounded,
                  color: AppColores.alertaOscuro)
              : onTap != null
                  ? const Icon(Icons.chevron_right_rounded)
                  : null),
      onTap: onTap,
    );
  }

  /// SL-9 (G09-6): fila de Ajustes con el SelectorIron de la
  /// casa en línea (icono + selector con su etiqueta), en vez
  /// de una fila que abría un diálogo simple propio. Participa
  /// del buscador de ajustes como _opcion y _switch.
  Widget _selectorAjuste<T>({
    required IconData icono,
    required String titulo,
    required T valor,
    required List<OpcionSelector<T>> opciones,
    // 1.36 H-B3 (136-837): Future para la envoltura con
    // try/catch + reversión, como _switch.
    required Future<void> Function(T?)? alCambiar,
    String? textoAyuda,
  }) {
    if (!coincideBusquedaAjuste(titulo, _busquedaAjustes)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 48,
            child: Icon(icono, size: 24),
          ),
          const SizedBox(width: AppEspacio.lg),
          Expanded(
            child: SelectorIron<T>(
              valor: valor,
              opciones: opciones,
              alCambiar: alCambiar == null
                  ? null
                  : (v) => _escrituraAjuste(() => alCambiar(v)),
              etiqueta: titulo,
              textoAyuda: textoAyuda,
            ),
          ),
        ],
      ),
    );
  }

  Widget _switch({
    required IconData icono,
    required String titulo,
    String? subtitulo,
    required bool valor,
    // 1.36 H-B3 (136-837): la escritura llega como Future
    // para envolverla en _escrituraAjuste (try/catch +
    // reversión), no como un ValueChanged mudo.
    required Future<void> Function(bool) onChanged,
    // F2E-11: un switch puede nacer deshabilitado (p. ej.
    // mientras una operación de Datos bloquea la zona).
    bool habilitado = true,
  }) {
    // 1.25 T113: filtro del buscador de ajustes.
    if (!coincideBusquedaAjuste(titulo, _busquedaAjustes)) {
      return const SizedBox.shrink();
    }
    return SwitchListTile(
      secondary: Icon(icono, size: 24),
      // F2E-05: el título del switch sale del mismo
      // sistema tipográfico que el de _opcion.
      title: Text(titulo, style: AppTexto.cuerpo),
      subtitle: subtitulo != null
          ? Text(subtitulo,
              style: AppTexto.metadato)
          : null,
      value: valor,
      onChanged: habilitado
          ? (v) => _escrituraAjuste(() => onChanged(v))
          : null,
    );
  }

  String _inicial() {
    final base = _nombreVisible ?? _auth.displayName;
    final t = base.trim();
    return t.isEmpty ? '?' : t[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron( 'Ajustes'),
      body: Column(
        children: [
          // SL-9 (G09-5): fuera la banda de sync repetida — la
          // sync se dice una sola vez, en la cabecera de la app.
          // 1.25 T113: buscador de ajustes en la cabecera.
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
            child: Row(
              children: [
                Expanded(
                  child: CampoTexto(
                    controller: _busquedaAjustesCtrl,
                    hint: 'Buscar un ajuste…',
                    icono: Icons.search_rounded,
                    onChanged: (v) =>
                        setState(() => _busquedaAjustes = v),
                  ),
                ),
                if (_busquedaAjustes.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.clear_rounded),
                    tooltip: 'Limpiar búsqueda',
                    onPressed: () {
                      _busquedaAjustesCtrl.clear();
                      setState(() => _busquedaAjustes = '');
                    },
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: _scrollAjustes,
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                // (Yunque R2-X1) si la carga del perfil
                // falló a mitad, se DICE aquí también (no
                // solo en el aviso al abrir): los valores
                // que se ven pueden ser los de por defecto,
                // no los del usuario.
                if (_cargaPerfilFallo)
                  // F2E-11: el fallo de lectura del perfil
                  // es una TARJETA de aviso con icono, un
                  // solo texto (rol errorTexto, no el
                  // AppColores.error crudo ni un Text
                  // suelto con estilo ad hoc) y «Reintentar»
                  // SIN salir de la pantalla.
                  Padding(
                    padding: const EdgeInsets.only(
                        bottom: AppEspacio.md),
                    child: Tarjeta(
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded,
                              color:
                                  AppColores.errorTexto(context)),
                          const SizedBox(width: AppEspacio.sm),
                          const Expanded(
                            child: Text(
                              'No se pudo leer tu perfil '
                              'completo: algunos valores se '
                              'muestran por defecto.',
                              style: AppTexto.cuerpo,
                            ),
                          ),
                          TextButton(
                            onPressed: () => _cargar(),
                            child: const Text('Reintentar'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_busquedaAjustes.isNotEmpty &&
                    !titulosPorSeccionAjustes.keys
                        // 1.36 H-B3 (136-834): el rol por
                        // fila vive DENTRO de
                        // seccionVisibleAjustes (antes solo
                        // se excluía Diagnóstico a mano y
                        // las demás filas solo-dueño hacían
                        // «visible» una sección vacía).
                        .any((sec) => seccionVisibleAjustes(
                            sec, _busquedaAjustes,
                            esDueno: _auth.isOwner)))
                  const EstadoVacio(
                    icono: Icons.search_off_rounded,
                    titulo: 'Ningún ajuste coincide',
                    subtitulo:
                        'Prueba con otra palabra: tema, pin, respaldo, bitácora…',
                  ),
                // ----- PERFIL -----
                _grupo('Perfil', [
                  if (_busquedaAjustes.isEmpty)
                  Center(
                    child: GestureDetector(
                      onTap: _cambiarAvatar,
                      child: _avatar != null
                          ? ClipRRect(
                              borderRadius:
                                  BorderRadius.circular(AppRadio.circular),
                              child: Image.file(_avatar!,
                                  width: 100,
                                  height: 100,
                                  fit: BoxFit.cover,
                                  // FLUIDEZ a2 (auditoría 1.52):
                                  // decodificación acotada por UN
                                  // eje a ~2× el hueco de 100 dp
                                  // (doctrina de providerFotoAcotada
                                  // en componentes.dart).
                                  cacheWidth: (200 *
                                          MediaQuery.devicePixelRatioOf(
                                              context))
                                      .round(),
                                  // A10-34·g: un avatar
                                  // ilegible (truncado,
                                  // borrado) cae a la
                                  // inicial, no a un hueco
                                  // roto en la cabecera.
                                  errorBuilder:
                                      (ctxImg, errImg, stackImg) =>
                                      Container(
                                        width: 100,
                                        height: 100,
                                        color:
                                            AppColores.naranja
                                                .withValues(
                                                    alpha: 0.2),
                                        alignment: Alignment.center,
                                        child: Text(_inicial(),
                                            style: AppTexto
                                                .display
                                                .copyWith(
                                                    color: AppColores
                                                        .naranja)),
                                      )),
                            )
                          : CircleAvatar(
                              radius: 50,
                              backgroundColor:
                                  AppColores.naranja.withValues(
                                      alpha: 0.2),
                              child: Text(_inicial(),
                                  style: AppTexto.display.copyWith(
                                      color:
                                          AppColores.naranja)),
                            ),
                    ),
                  ),
                  // F2E-10: «Cambiar foto» se condiciona
                  // igual que su avatar — durante una
                  // búsqueda el avatar se oculta y el botón
                  // quedaba huérfano sobre resultados ajenos.
                  if (_busquedaAjustes.isEmpty)
                  Center(
                    child: TextButton.icon(
                      icon: const Icon(Icons.photo_camera_rounded,
                          size: 16),
                      label: const Text('Cambiar foto'),
                      onPressed: _cambiarAvatar,
                    ),
                  ),
                  _opcion(
                    icono: Icons.badge_rounded,
                    titulo: 'Nombre visible',
                    subtitulo:
                        _nombreVisible ?? 'Igual que tu usuario',
                    onTap: () => _editarTexto(
                      titulo: 'Nombre visible',
                      valorActual: _nombreVisible,
                      etiqueta: 'Cómo quieres que te llame la app',
                      guardar: _perfil.setNombreVisible,
                    ),
                  ),
                  _opcion(
                    icono: Icons.person_outline_rounded,
                    // 1.47 (G147-09, AJ-05): «Usuario», lo
                    // que la fila enseña de verdad — «Cuenta»
                    // se pisaba con «Nombre visible».
                    titulo: 'Usuario',
                    subtitulo: _auth.displayName,
                    esDato: true,
                  ),
                  _opcion(
                    icono: Icons.shield_rounded,
                    titulo: 'Rol',
                    subtitulo: _rolTexto(),
                    esDato: true,
                  ),
                  _opcion(
                    icono: Icons.phone_rounded,
                    titulo: 'Móvil',
                    subtitulo: _movil ?? 'Sin registrar',
                    onTap: () => _editarCampo(
                      titulo: 'Número móvil',
                      valorActual: _movil,
                      etiqueta: 'Móvil (8 dígitos)',
                      validar: validarTelefono,
                      errorMsg:
                          'Móvil inválido: 8 dígitos empezando con 5 o 6',
                      guardar: _perfil.setMovil,
                    ),
                  ),
                  _opcion(
                    icono: Icons.credit_card_rounded,
                    titulo: 'Carnet',
                    subtitulo: _carnet ?? 'Sin registrar',
                    onTap: () => _editarCampo(
                      titulo: 'Carnet de identidad',
                      valorActual: _carnet,
                      etiqueta: 'Carnet',
                      validar: validarCarnet,
                      errorMsg:
                          'Carnet inválido: escribe los dígitos del carnet',
                      guardar: _perfil.setCarnet,
                    ),
                  ),
                ], clave: _claveSeccionPerfil),

                // ----- APARIENCIA -----
                _grupo('Apariencia', [
                  _opcion(
                    icono: Icons.palette_rounded,
                    titulo: 'Tema',
                    subtitulo: _temaEtiqueta(_tema),
                    onTap: _elegirTema,
                  ),
                  // 1.25 T113: también pasa por el buscador.
                  if (coincideBusquedaAjuste('Tamaño de letra', _busquedaAjustes))
                  // Corrección ronda 3 (Neon, gestion-tipo-sis):
                  // esta fila vivía en su PROPIA Tarjeta dentro
                  // de la Tarjeta del grupo «Apariencia» (doble
                  // borde, doble sombra y doble margen que
                  // estrechaba el deslizador). La fila va
                  // directa en el grupo, como las demás.
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.xs),
                    child: Row(
                        children: [
                          Icon(Icons.format_size_rounded,
                              size: 24,
                              color: AppColores.textoSecundario(context)),
                          const SizedBox(width: 16),
                          const Expanded(
                              child: Text('Tamaño de letra',
                                  style: AppTexto.cuerpo)),
                          Expanded(
                            flex: 2,
                            child: Slider(
                              value: _tamanoLetra,
                              min: 0.85,
                              max: 1.3,
                              divisions: 9,
                              // Yunque 3 (K3-4): la burbuja
                              // anuncia el % EFECTIVO (F-9),
                              // no el de la app: en la zona de
                              // clamp la etiqueta ya no promete
                              // un cambio que no ocurre.
                              label:
                                  '${anuncioEscalaLetra(_tamanoLetra, _escalaSistema).porcentaje}%',
                              onChanged: (v) =>
                                  setState(() => _tamanoLetra = v),
                              // 1.36 H-B3 (136-837): la
                              // escritura del deslizador también
                              // va envuelta (fallo = aviso +
                              // reversión vía _cargar).
                              onChangeEnd: (v) => _escrituraAjuste(
                                  () => ThemeController.setFontScale(v)),
                            ),
                          ),
                        ],
                    ),
                  ),
                  // Yunque 3 (K3-4): aviso de la zona muerta —
                  // cuando app × sistema entra en el techo o el
                  // suelo de F-9, mover el deslizador ya no
                  // cambia la letra; se dice, no se esconde.
                  if (coincideBusquedaAjuste(
                          'Tamaño de letra', _busquedaAjustes) &&
                      anuncioEscalaLetra(_tamanoLetra, _escalaSistema)
                          .limitado)
                    Padding(
                      padding: const EdgeInsets.only(
                          left: AppEspacio.xs, top: AppEspacio.xs),
                      child: Text(
                          'Limitado por la escala del sistema',
                          style: AppTexto.metadato.copyWith(
                              color: AppColores.textoSecundario(
                                  context))),
                    ),

                  // v1.2.5 (3.2): vibración háptica tras confirmaciones.
                  _switch(
                    icono: Icons.vibration_rounded,
                    titulo: 'Vibración',
                    subtitulo:
                        'Vibra suave al confirmar una acción',
                    valor: _vibracion,
                    onChanged: (v) async {
                      await _perfil.setVibracion(v);
                      // 1.35 (UI-02): la capa háptica Tacto
                      // obedece el ajuste al momento.
                      Tacto.fijarHabilitado(v);
                      if (mounted) {
                        setState(() => _vibracion = v);
                      }
                    },
                  ),
                  // v1.2.5 (3.4): alto contraste.
                  _switch(
                    icono: Icons.contrast_rounded,
                    titulo: 'Alto contraste',
                    subtitulo:
                        'Texto y bordes más marcados',
                    valor: _altoContraste,
                    onChanged: (v) async {
                      await ThemeController.setAltoContraste(v);
                      if (mounted) {
                        setState(() => _altoContraste = v);
                      }
                    },
                  ),
                  // 1.35 (UI-20): reducir movimiento de la
                  // app, junto al resto de la apariencia.
                  _switch(
                    icono: Icons.motion_photos_off_rounded,
                    titulo: 'Reducir movimiento',
                    subtitulo:
                        'Menos animaciones en toda la app',
                    valor: _reducirMovimiento,
                    onChanged: (v) async {
                      await ThemeController.setReducirMovimiento(v);
                      if (mounted) {
                        setState(() => _reducirMovimiento = v);
                      }
                    },
                  ),
                ]),
                // Bloque 1: acciones al deslizar en Buscar.
                _grupo('Buscar cliente', [
                  _selectorAjuste<String>(
                    icono: Icons.swipe_right_rounded,
                    titulo: 'Deslizar a la derecha',
                    valor: _swipeDer,
                    opciones: [
                      for (final v in [
                        'ninguna',
                        'cobrar',
                        'diario',
                        'venta',
                        'editar'
                      ])
                        OpcionSelector(v, _etiquetaSwipe(v)),
                    ],
                    alCambiar: (v) async {
                      if (v == null) return;
                      await _perfil.setSwipeBuscarDer(v);
                      if (mounted) setState(() => _swipeDer = v);
                    },
                  ),
                  _selectorAjuste<String>(
                    icono: Icons.swipe_left_rounded,
                    titulo: 'Deslizar a la izquierda',
                    valor: _swipeIzq,
                    opciones: [
                      for (final v in [
                        'ninguna',
                        'cobrar',
                        'diario',
                        'venta',
                        'editar'
                      ])
                        OpcionSelector(v, _etiquetaSwipe(v)),
                    ],
                    alCambiar: (v) async {
                      if (v == null) return;
                      await _perfil.setSwipeBuscarIzq(v);
                      if (mounted) setState(() => _swipeIzq = v);
                    },
                  ),
                ]),
                // ----- NOTIFICACIONES -----
                _grupo('Notificaciones', [
                  _opcion(
                    icono: Icons.notifications_rounded,
                    titulo: 'Mis avisos',
                    subtitulo:
                        'Vencimientos, cumpleaños y sincronización',
                    onTap: () =>
                        Navigator.of(context).push(
                            RutaIron(
                                builder: (_) =>
                                    const AvisosScreen())),
                  ),
                  _switch(
                    icono: Icons.sync_rounded,
                    titulo: 'Avisar si llevo sin sincronizar',
                    subtitulo:
                        'Te avisa si pasa mucho tiempo sin sincronizar',
                    valor: _recordatorio,
                    onChanged: (v) async {
                      await _perfil.setRecordatorioSync(v);
                      if (mounted) {
                        setState(() => _recordatorio = v);
                      }
                    },
                  ),
                  if (_recordatorio)
                    _selectorAjuste<int>(
                      icono: Icons.schedule_rounded,
                      titulo: 'Cada cuánto avisar',
                      valor: _horasAviso,
                      opciones: const [
                        OpcionSelector(4, '4 horas'),
                        OpcionSelector(8, '8 horas'),
                        OpcionSelector(12, '12 horas'),
                        OpcionSelector(24, '24 horas'),
                      ],
                      alCambiar: (v) async {
                        if (v == null) return;
                        await _perfil.setHorasAviso(v);
                        if (mounted) setState(() => _horasAviso = v);
                      },
                    ),
                  _switch(
                    icono: Icons.sync_problem_rounded,
                    titulo: 'Avisar si falla la sincronización',
                    subtitulo:
                        'Te alerta en pantalla cuando una sincronización no logra completarse',
                    valor: _avisoFalloSync,
                    onChanged: (v) async {
                      await _perfil.setAvisoFalloSync(v);
                      if (mounted) {
                        setState(() => _avisoFalloSync = v);
                      }
                    },
                  ),
                ]),
                // F3B-27: el PIN dañado exige un siguiente
                // paso — su aviso vive en tarjeta
                // persistente junto a su sección, con
                // estado y acción, no en un snack.
                if (_pinDanado && _busquedaAjustes.isEmpty)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.md),
                    child: TarjetaAvisoPersistente(
                      icono: Icons.pin_rounded,
                      titulo: 'Tu PIN rápido está dañado',
                      texto: 'El guardado del PIN no se puede '
                          'verificar: el bloqueo automático no '
                          'se puede activar hasta repararlo. '
                          'La reparación crea un PIN nuevo con '
                          'la contraseña de tu cuenta.',
                      textoAccion: 'Reparar el PIN',
                      onAccion: _configurarPin,
                      esError: true,
                    ),
                  ),
                // ----- SEGURIDAD -----
                _grupo('Seguridad', [
                  _opcion(
                    icono: Icons.key_rounded,
                    titulo: 'Cambiar contraseña',
                    subtitulo:
                        'La de tu cuenta del gym; se aplica al instante',
                    onTap: _cambiarClave,
                  ),
                  _switch(
                    icono: Icons.phonelink_lock_rounded,
                    titulo: 'Vincular a este dispositivo',
                    subtitulo:
                        'Avisa si entras desde otro teléfono',
                    valor: _vincular,
                    onChanged: (v) async {
                      await _perfil
                          .setVincularDispositivo(v);
                      if (v) {
                        final devId =
                            await _perfil.getDeviceId();
                        await _perfil
                            .setDispositivoVinculado(
                                _auth.username, devId);
                      }
                      if (mounted) {
                        setState(() => _vincular = v);
                      }
                    },
                  ),
                  _opcion(
                    icono: Icons.pin_rounded,
                    aviso: _pinDanado,
                    titulo: 'PIN rápido',
                    subtitulo: _tienePin
                        ? _pinDanado
                            // Y2 (D-01): el daño se nombra en
                            // la propia fila, con su salida.
                            ? 'Dañado — toca para repararlo'
                            : 'Configurado (4 dígitos)'
                        : 'Sin configurar',
                    onTap: _configurarPin,
                  ),
                  _selectorAjuste<int>(
                    icono: Icons.timer_rounded,
                    titulo: 'Bloqueo automático',
                    valor: _bloqueoMinutos,
                    opciones: [
                      for (final m in [0, 1, 5, 15, 30])
                        OpcionSelector(m, _bloqueoEtiqueta(m)),
                    ],
                    // P-GES-77 (GES-027 A-03, ALTA): el bloqueo
                    // automático NO se puede activar con el PIN
                    // DAÑADO — el selector ya no exige solo
                    // «tiene PIN»: exige PIN SANO
                    // (bloqueoAutomaticoActivable, sis_admin).
                    // Con el PIN dañado la ayuda manda a
                    // repararlo (la reparación va por la
                    // contraseña de la cuenta, en el diálogo
                    // del PIN).
                    textoAyuda: !_tienePin
                        ? 'Primero configura un PIN rápido'
                        : _pinDanado
                            ? 'El PIN está dañado: repáralo antes de activar el bloqueo automático'
                            : null,
                    alCambiar: bloqueoAutomaticoActivable(
                            pin: !_tienePin
                                ? EstadoPin.sinPin
                                : _pinDanado
                                    ? EstadoPin.danado
                                    : EstadoPin.sano)
                        ? (v) async {
                            if (v == null) return;
                            await _perfil.setBloqueoMinutos(v);
                            if (mounted) {
                              setState(() => _bloqueoMinutos = v);
                            }
                          }
                        : null,
                  ),
                ]),

                // F3B-27: estados de Datos que exigen un
                // siguiente paso — tarjetas persistentes
                // junto a su sección, cada una con su
                // estado y su acción; resuelto el paso, la
                // tarjeta desaparece sola.
                if (_busquedaAjustes.isEmpty &&
                    _exencionBateria != null &&
                    _exencionBateria != EstadoExencionBateria.activa)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.md),
                    child: TarjetaAvisoPersistente(
                      icono: Icons.battery_saver_rounded,
                      titulo: _exencionBateria ==
                              EstadoExencionBateria.inactiva
                          ? 'La subida en segundo plano no tiene permiso'
                          : 'No se pudo comprobar el permiso de batería',
                      texto: 'Sin la exención de batería, el '
                          'teléfono puede detener la subida '
                          'cuando la app está cerrada y los '
                          'cambios tardarían en llegar al '
                          'servidor.',
                      textoAccion: 'Pedir la exención',
                      onAccion: _pedirExencionBateria,
                    ),
                  ),
                if (_busquedaAjustes.isEmpty &&
                    _auth.isOwner &&
                    _archivosSinSubir > 0)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.md),
                    child: TarjetaAvisoPersistente(
                      icono: Icons.backup_rounded,
                      titulo: 'El respaldo quedaría incompleto',
                      texto: 'Hay $_archivosSinSubir '
                          '${_archivosSinSubir == 1 ? 'archivo sin subir' : 'archivos sin subir'} '
                          '(fotos o comprobantes de este '
                          'teléfono) que el respaldo no incluye. '
                          'Sincroniza primero y exporta después.',
                      textoAccion: 'Ver la sincronización',
                      onAccion: () => Navigator.of(context).push(
                          RutaIron(builder: (_) => const ColaScreen())),
                    ),
                  ),
                if (_busquedaAjustes.isEmpty &&
                    _resyncEnSeguimiento != null)
                  Padding(
                    padding:
                        const EdgeInsets.only(bottom: AppEspacio.md),
                    child: TarjetaAvisoPersistente(
                      icono: Icons.sync_rounded,
                      titulo: '${_resyncEnSeguimiento!.n} '
                          '${_resyncEnSeguimiento!.n == 1 ? 'foto de' : 'fotos de'} '
                          '${_resyncEnSeguimiento!.tipo} en cola de subida',
                      texto: 'La resincronización quedó en '
                          'curso. Si alguna foto falla, se ve '
                          'en la cola de sincronización.',
                      textoAccion: 'Seguir la subida',
                      onAccion: () => Navigator.of(context).push(
                          RutaIron(builder: (_) => const ColaScreen())),
                    ),
                  ),
                // ----- DATOS -----
                _grupo('Datos', [
                  _switch(
                    icono: Icons.cloud_upload_rounded,
                    titulo: 'Sincronizar al abrir la app',
                    subtitulo:
                        'Sube lo pendiente en segundo plano',
                    // F2E-11: el bloqueo por operación de
                    // Datos también cubre este switch.
                    habilitado: !_datosOcupado,
                    valor: _autoSync,
                    onChanged: (v) async {
                      await _perfil.setAutoSync(v);
                      if (mounted) {
                        setState(() => _autoSync = v);
                      }
                    },
                  ),
                  // 1.23 (sync en 2º plano, sello de Argón): la
                  // exención de batería es por PAQUETE y se pide
                  // a mano aquí — nunca tras el login (el diálogo
                  // pausa la app y corta el arranque).
                  _opcion(
                    icono: Icons.battery_saver_rounded,
                    titulo: 'Subida en segundo plano',
                    subtitulo: switch (_exencionBateria) {
                      null => 'Comprobando…',
                      EstadoExencionBateria.activa =>
                        'La app puede subir aunque esté cerrada',
                      EstadoExencionBateria.inactiva =>
                        'El teléfono puede detener la subida '
                            'cuando la app está cerrada. '
                            'Toca para pedir que no la detenga',
                      EstadoExencionBateria.desconocida =>
                        'No se pudo comprobar. '
                            'Toca para intentarlo',
                    },
                    trailing: _exencionBateria == null
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2),
                          )
                        : null,
                    onTap: _pedirExencionBateria,
                  ),
                  if (_auth.isOwner)
                    _opcion(
                      icono: Icons.backup_rounded,
                      aviso: _archivosSinSubir > 0,
                      titulo: 'Exportar respaldo',
                      // 136-836: el subtítulo refleja los
                      // archivos pendientes REALES.
                      subtitulo: _sinSubirFallo
                          ? 'No se pudo comprobar cuántos archivos '
                              'quedan sin subir'
                          : _archivosSinSubir > 0
                              ? 'Hay $_archivosSinSubir '
                                  '${_archivosSinSubir == 1 ? 'archivo' : 'archivos'} '
                                  'sin subir que el respaldo no incluye'
                              : 'Guarda la base de datos para compartirla',
                      // 1.36 H-B3 (136-844): progreso y
                      // bloqueo mientras una operación larga
                      // de Datos corre.
                      trailing: _trailingOperacion('exportar'),
                      onTap: _datosOcupado
                          ? null
                          : () => _conOperacionDatos(
                              'exportar', _exportarRespaldo),
                    ),
                  // 1.23 (cierre F-7, regla de Jc 2026-11-04):
                  // importar NO es solo del dueño (exportar sí):
                  // la opción se ve para todo el staff y la
                  // protección es la salvaguarda de material sin
                  // subir dentro de _importarRespaldo.
                  _opcion(
                    icono: Icons.cloud_download_rounded,
                    titulo: 'Importar respaldo',
                    subtitulo:
                        'Restaura los datos desde un archivo',
                    trailing: _trailingOperacion('importar'),
                    onTap: _datosOcupado
                        ? null
                        : () => _conOperacionDatos(
                            'importar', _importarRespaldo),
                  ),
                  _opcion(
                    icono: Icons.storage_rounded,
                    titulo: 'Espacio usado',
                    // F2E-12: subtítulo = el total, con su
                    // frase propia (antes, el último renglón
                    // de un texto con saltos: frágil y vacío
                    // si el texto acababa en salto de línea).
                    subtitulo: _espacioTexto ??
                        'Toca para ver el detalle',
                    // F2E-11: «Espacio usado» también queda
                    // cubierto por el bloqueo de Datos.
                    // A10-32·g: «Ver espacio» pasa por
                    // _conOperacionDatos como el resto de
                    // operaciones de Datos (ocupado + spinner).
                    onTap: _datosOcupado
                        ? null
                        : () => _conOperacionDatos('espacio', _verEspacio),
                  ),
                  if (_auth.isOwner)
                    _opcion(
                      icono: Icons.cleaning_services_rounded,
                      titulo: 'Limpiar caché de fotos',
                      subtitulo:
                          'Libera espacio; se descargan al sincronizar',
                      trailing: _trailingOperacion('limpiar'),
                      onTap: _datosOcupado
                          ? null
                          : () => _conOperacionDatos(
                              'limpiar', _limpiarCache),
                    ),
                  // v1.2.3: resincronizar fotos (solo dueño) - implementado
                  if (_auth.isOwner)
                    _opcion(
                      icono: Icons.sync_rounded,
                      titulo: 'Resincronizar fotos de clientes',
                      subtitulo:
                          'Re-sube fotos que no se sincronizaron',
                      trailing:
                          _trailingOperacion('resync_clientes'),
                      onTap: _datosOcupado
                          ? null
                          : () => _conOperacionDatos('resync_clientes',
                              () => _resincronizarFotos('clientes')),
                    ),
                  if (_auth.isOwner)
                    _opcion(
                      icono: Icons.sync_rounded,
                      titulo: 'Resincronizar fotos de suplementos',
                      subtitulo:
                          'Re-sube fotos que no se sincronizaron',
                      trailing:
                          _trailingOperacion('resync_suplementos'),
                      onTap: _datosOcupado
                          ? null
                          : () => _conOperacionDatos(
                              'resync_suplementos',
                              () => _resincronizarFotos('suplementos')),
                    ),
                ], clave: _claveSeccionRespaldo),
                // ----- NÓMINA (solo dueño) -----
                // 1.41 (G41, A1): la tarifa por cliente se
                // edita AQUÍ (App y Reglas), no dentro de la
                // pantalla de Nómina; escribe la misma clave
                // compartida de siempre.
                if (_auth.isOwner)
                  _grupo('Nómina', [
                    const Padding(
                      padding: EdgeInsets.only(
                          top: AppEspacio.sm, bottom: AppEspacio.sm),
                      child: Text(
                        'Lo que gana cada entrenador por cada '
                        'cliente que pagó su mensualidad. Es la '
                        'tarifa de la nómina del mes.',
                        style: AppTexto.secundario,
                      ),
                    ),
                    // F2E-09: geometría en columna — etiqueta,
                    // campo a ancho completo y botón debajo:
                    // no se rompe a 360 dp ni con letra grande,
                    // y el aviso de cambios sin guardar va
                    // junto al botón.
                    Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'CUP por cada cliente que pagó:',
                          style: AppTexto.cuerpo,
                        ),
                        const SizedBox(height: AppEspacio.sm),
                        CampoMoneda(
                          controller: _tarifaNominaCtrl,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: AppEspacio.sm),
                        Row(children: [
                          BotonPrimario(
                            texto: 'Guardar',
                            cargando: _guardandoTarifaNomina,
                            onPressed: _guardandoTarifaNomina
                                ? null
                                : _guardarTarifaNomina,
                            expandido: false,
                          ),
                          const SizedBox(width: AppEspacio.md),
                          if (_tarifaNominaCtrl.text.trim() !=
                              _tarifaNominaCargada)
                            Expanded(
                              child: Text(
                                'Cambios sin guardar',
                                style: AppTexto.metadato.copyWith(
                                    color:
                                        AppColores.alertaOscuro),
                              ),
                            ),
                        ]),
                        // A10-31·a: el pendiente de
                        // distribución se VE hasta que entre.
                        if (_tarifaPendienteDistribuir)
                          Padding(
                            padding:
                                const EdgeInsets.only(top: AppEspacio.sm),
                            child: Text(
                              'Guardada aquí, pendiente de distribuir',
                              style: AppTexto.metadato.copyWith(
                                  color: AppColores.alertaOscuro),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppEspacio.sm),
                  ]),
                // ----- DIAGNÓSTICO (solo dueño) -----
                if (_auth.isOwner) _grupo('Diagnóstico', [
                  // 1.47 (G147-08, AJ-04): las cuatro
                  // operaciones de la bitácora viven tras
                  // esta única fila, en su hoja explicada
                  // (_abrirHojaBitacora). El icono es propio
                  // (G147-09, AJ-07): bug_report queda solo
                  // para «Reportar problema».
                  if (_auth.isOwner)
                    _opcion(
                      icono: Icons.receipt_long_rounded,
                      titulo: 'Bitácora',
                      subtitulo:
                          'Exportar o reiniciar el registro de la app',
                      trailing: _trailingOperacion('bitacora'),
                      onTap: _datosOcupado ? null : _abrirHojaBitacora,
                    ),
                ]),

                // ----- ACERCA DE -----
                _grupo('Acerca de', [
                  // 1.47 (G147-06, AJ-01): «Versión» es
                  // DATO — la versión instalada, sin chequeo
                  // propio. El chequeo legado contra GitHub
                  // se retiró: dictaba un veredicto paralelo
                  // que podía contradecir al canal real y
                  // prometía un enlace de descarga que ya
                  // no existe, falso desde la 1.43. La
                  // única puerta a actualizar es
                  // la fila «Actualización» de debajo. Con la
                  // retirada muere también el spinner eterno
                  // de esta fila (AJ-03, familia
                  // ACT-G146-BUSCANDO).
                  ConVersion(
                    builder: (v) => _opcion(
                      icono: Icons.info_rounded,
                      titulo: 'Versión',
                      subtitulo: v,
                      esDato: true,
                    ),
                  ),
                  // PORTE 1.43 (P3): la fila del
                  // actualizador — abre la habitación
                  // única (P4) y su subtítulo es el estado
                  // real del controlador (al día /
                  // disponible / descargando / preparando
                  // / lista).
                  _opcion(
                    icono: Icons.system_update_rounded,
                    aviso: _ofertaActualizacion != null,
                    titulo: 'Actualización',
                    subtitulo: textoEstadoFilaActualizacion(
                      oferta: _ofertaActualizacion,
                      estado: _estadoActualizacion,
                      comprobada: _actualizacionComprobada,
                      comprobadaEn: _actualizacionComprobadaEn,
                    ),
                    onTap: () async {
                      await abrirActualizarApp(context,
                          oferta: _ofertaActualizacion);
                      if (mounted) {
                        unawaited(_refrescarActualizacion());
                      }
                    },
                  ),
                  // 1.47 (G147-07, AJ-02): UNA sola puerta
                  // a las novedades — «Novedades de mi
                  // versión» era un subconjunto exacto de
                  // «Lo nuevo». La fila abre la vitrina de
                  // mi versión (la instalada y la anterior)
                  // y el historial completo vive dentro de
                  // la propia vitrina (conHistorial).
                  _opcion(
                    icono: Icons.auto_awesome_rounded,
                    titulo: 'Novedades',
                    subtitulo:
                        'Lo que trajo tu versión y la anterior',
                    onTap: () => mostrarVitrinaNovedades(
                      context,
                      novedadesDeMiVersion(),
                      titulo: 'Novedades',
                      conHistorial: true,
                    ),
                  ),
                  _opcion(
                    icono: Icons.bug_report_rounded,
                    titulo: 'Reportar problema',
                    subtitulo: 'Escríbenos por WhatsApp',
                    onTap: _reportarWhatsApp,
                  ),
                  if (_auth.isOwner)
                    _opcion(
                      icono: Icons.restart_alt_rounded,
                      titulo: 'Restablecer ajustes',
                      subtitulo:
                          'Volver a los valores por defecto',
                      onTap: _restablecer,
                    ),
                ]),
                const SizedBox(height: 24),
                Center(
                  child: Text('© Creado por JcTr0602',
                      style: AppTexto.minuscula.copyWith(
                          color: AppColores.textoSecundario(
                              context))),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// 1.28 (M5-A10/R1M5-7): diálogo de edición de texto de
/// Ajustes como StatefulWidget con dispose (regla de la
/// casa). Devuelve el texto tecleado al pulsar Guardar;
/// null si se cancela.
class _DialogoEditarTextoAjustes extends StatefulWidget {
  final String titulo;
  final String valorInicial;
  final String etiqueta;
  final TextInputType teclado;

  /// 1.36 H-B1 (136-321): validador en-diálogo (null = ok).
  final String? Function(String)? validar;

  const _DialogoEditarTextoAjustes({
    required this.titulo,
    required this.valorInicial,
    required this.etiqueta,
    required this.teclado,
    this.validar,
  });

  @override
  State<_DialogoEditarTextoAjustes> createState() =>
      _DialogoEditarTextoAjustesState();
}

class _DialogoEditarTextoAjustesState
    extends State<_DialogoEditarTextoAjustes> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.valorInicial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: widget.titulo,
      iconoTitulo: Icons.edit_rounded,
      contenido: CampoTexto(
        controller: _ctrl,
        etiqueta: widget.etiqueta,
        teclado: widget.teclado,
        errorText: _error,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        BotonPrimario(
            texto: 'Guardar',
            expandido: false,
            onPressed: () {
              final e = widget.validar?.call(_ctrl.text);
              if (e != null) {
                setState(() => _error = e);
                return;
              }
              Navigator.pop(context, _ctrl.text);
            }),
      ],
    );
  }
}

/// 1.28 (M5-A10/R1M5-7): diálogo de edición de campo
/// numérico de Ajustes, StatefulWidget con dispose.
/// Devuelve el texto tecleado o null si se cancela.
class _DialogoEditarCampoAjustes extends StatefulWidget {
  final String titulo;
  final String valorInicial;
  final String etiqueta;

  /// 1.36 H-B1 (136-321): validación en-diálogo.
  final bool Function(String)? validar;
  final String? errorMsg;

  const _DialogoEditarCampoAjustes({
    required this.titulo,
    required this.valorInicial,
    required this.etiqueta,
    this.validar,
    this.errorMsg,
  });

  @override
  State<_DialogoEditarCampoAjustes> createState() =>
      _DialogoEditarCampoAjustesState();
}

class _DialogoEditarCampoAjustesState
    extends State<_DialogoEditarCampoAjustes> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.valorInicial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: widget.titulo,
      iconoTitulo: Icons.edit_rounded,
      // 1.36 H-B3 (136-843): CampoTexto de la casa, no un
      // TextField crudo con su propia decoración.
      contenido: CampoTexto(
        controller: _ctrl,
        etiqueta: widget.etiqueta,
        teclado: TextInputType.number,
        formateadores: [
          FilteringTextInputFormatter.digitsOnly,
        ],
        errorText: _error,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        BotonPrimario(
            texto: 'Guardar',
            expandido: false,
            onPressed: () {
              final v = _ctrl.text.trim();
              // F2E-09: el vacío también valida, con su
              // mensaje visible (antes hacía pop en
              // silencio o fallaba sin explicación).
              if (v.isEmpty) {
                setState(() => _error =
                    widget.errorMsg ?? 'Escribe un valor');
                return;
              }
              if (widget.validar != null &&
                  !widget.validar!(v)) {
                setState(() => _error = widget.errorMsg);
                return;
              }
              Navigator.pop(context, _ctrl.text);
            }),
      ],
    );
  }
}

/// 1.28 (M5-A10/R1M5-7): diálogo «Cambiar contraseña»
/// como StatefulWidget con dispose. Devuelve los tres
/// valores tecleados; la validación y el cambio los
/// hace el llamador, como antes.
class _DialogoCambiarClave extends StatefulWidget {
  const _DialogoCambiarClave();

  @override
  State<_DialogoCambiarClave> createState() =>
      _DialogoCambiarClaveState();
}

class _DialogoCambiarClaveState extends State<_DialogoCambiarClave> {
  final _actual = TextEditingController();
  final _nueva = TextEditingController();
  final _nueva2 = TextEditingController();

  // 1.36 H-B1 (136-321): errores dentro del diálogo.
  String? _errorNueva;
  String? _errorNueva2;

  @override
  void dispose() {
    _actual.dispose();
    _nueva.dispose();
    _nueva2.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Cambiar contraseña',
      iconoTitulo: Icons.key_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CampoTexto(
                controller: _actual,
                obscure: true,
                etiqueta: 'Contraseña actual'),
            const SizedBox(height: 8),
            CampoTexto(
                controller: _nueva,
                obscure: true,
                etiqueta: 'Nueva contraseña',
                onChanged: (_) {
                  if (_errorNueva != null) {
                    setState(() => _errorNueva = null);
                  }
                },
                errorText: _errorNueva),
            const SizedBox(height: 8),
            CampoTexto(
                controller: _nueva2,
                obscure: true,
                etiqueta: 'Repite la nueva',
                onChanged: (_) {
                  if (_errorNueva2 != null) {
                    setState(() => _errorNueva2 = null);
                  }
                },
                errorText: _errorNueva2),
          ],
        ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        BotonPrimario(
            texto: 'Cambiar',
            expandido: false,
            onPressed: () {
              // 136-321: coincidencia y mínimo se validan
              // AQUÍ (antes el diálogo cerraba y el aviso
              // caía en Ajustes, con lo tecleado perdido).
              setState(() {
                _errorNueva = _nueva.text.length < 6
                    ? 'La nueva debe tener al menos 6 caracteres'
                    : null;
                _errorNueva2 = _nueva.text != _nueva2.text
                    ? 'Las contraseñas nuevas no coinciden'
                    : null;
              });
              if (_errorNueva != null || _errorNueva2 != null) {
                return;
              }
              Navigator.pop(context, (
                actual: _actual.text,
                nueva: _nueva.text,
                nueva2: _nueva2.text,
              ));
            }),
      ],
    );
  }
}

