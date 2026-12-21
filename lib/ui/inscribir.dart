/// Inscripción de cliente con foto (offline-first).
///
/// Solo se encola al confirmar el resumen: escribir el nombre no genera
/// ninguna operación (el "Pendiente a entregar" solo cuenta operaciones
/// confirmadas).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../auth.dart';
import '../cliente_banco.dart';
import '../clientes_cli.dart';
import '../invitados.dart';
import '../localdb.dart';
import '../fotos_cola.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../precio_cobro.dart' show PrecioNoDisponible;
import '../sync.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'dialogo_confirmar_inscripcion.dart';
import 'diseno.dart';
import 'permisos_ui.dart';
import 'primitivas.dart';
import 'foto_elegir.dart';
import 'invitados.dart';
import 'widgets.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// 1.39 (G2-02, PURO): ¿un período «tipo:» (tipo de pago
/// personalizado, ej. «Oferta 50%») puede guardarse? Solo con
/// un tipo ELEGIDO y con días y monto positivos: sin selección
/// el alta salía de 30 días a 0 CUP. Lo usan el guardado
/// (_guardarAhora) y la barra de completitud
/// (_membresiaOkSegunGuardado), para que digan lo mismo.
bool tipoCustomListoParaGuardar({
  required bool haySeleccion,
  required int dias,
  required double monto,
}) =>
    haySeleccion && dias > 0 && monto > 0;

/// 20×20 T5 · S04-02 (pura): ¿la fecha de inicio cae ANTES
/// del mes en curso? Entonces el pago se asienta en la
/// caja y la nómina de otro mes y elegirla exige la
/// confirmación que lo nombra (en _elegirFechaInicio).
bool inicioExigeConfirmacionRetroceso(String iso, String hoyIso) {
  if (iso.length < 7 || hoyIso.length < 7) return false;
  // El prefijo 'aaaa-mm' ordena como el calendario: basta
  // comparar el mes de la fecha con el mes en curso.
  return iso.substring(0, 7).compareTo(hoyIso.substring(0, 7)) < 0;
}

/// 20×20 T5 · S04-01: NO hay mapa de precios de referencia:
/// ningún precio se pinta si no es el vigente cargado por
/// _precios (el antiguo mapa 2000/600/1200/2500 quedó
/// desfasado de los ajustes vivos — 4000/5000 — y se
/// pintaba como cifra durante la carga). Mientras los
/// vigentes no llegan, las etiquetas dicen «cargando…» y
/// con error «no disponible»; el cobro pasa por _precios.

/// 1.49 (A6d-15): el filtro de no-digitos del carnet, una
/// sola instancia (antes RegExp nuevo por llamada).
final RegExp reNoDigitosInscripcion = RegExp(r'[^0-9]');

class InscribirScreen extends StatefulWidget {
  /// v1.5.0 (Bloque G): conversión de un invitado — la pantalla se
  /// abre pre-llenada desde la bandeja de Invitados y la op
  /// `inscribir` lleva `invitado_id`, `conversion_uuid` y las
  /// medidas sincronizadas del invitado.
  final DatosConversionInvitado? conversion;

  /// 1.32 (Compuerta 5): foto recuperada al rehidratar — la
  /// cáscara raíz la ofrece tras un cierre de Android a mitad
  /// del selector y, si se acepta, Inscribir nace con ella
  /// puesta (la misma ranura que llena _tomarFoto).
  final File? fotoInicial;

  /// 1.50 (B4a-04): pre-llenado desde el vacío de Buscar —
  /// lo tecleado que no encontró a nadie nace escrito en el
  /// formulario (nombre o teléfono según su forma), con el
  /// patrón de `clienteInicialId` de Suplementos.
  final String? nombreInicial;
  final String? telefonoInicial;
  const InscribirScreen(
      {super.key,
      this.conversion,
      this.fotoInicial,
      this.nombreInicial,
      this.telefonoInicial});
  @override
  State<InscribirScreen> createState() => _InscribirScreenState();
}

class _InscribirScreenState extends State<InscribirScreen> {
  // 1.25 T61: claves de las tres secciones para que la
  // barra de pasos salte a cada una.
  final _claveDatos = GlobalKey();
  final _claveMembresia = GlobalKey();
  final _claveFoto = GlobalKey();

  final _nombre = TextEditingController();
  final _telefono = TextEditingController();
  final _carnet = TextEditingController();
  final _dias = TextEditingController();
  final _monto = TextEditingController();
  // 1.25 T117 (F1-66): notas opcionales de la inscripción; viajan
  // en la op y quedan guardadas en la ficha del cliente.
  final _notas = TextEditingController();
  // 1.25 T117 (F1-61): el futuro de precios se crea UNA sola vez;
  // antes se creaba dentro de build y el FutureBuilder se reiniciaba
  // (con su parpadeo) en cada reconstrucción.
  late Future<Map<String, double>> _preciosFut;
  // 1.48 (F2A-09): el sexo NO nace precontestado como
  // «Masculino» — nace sin elegir y los chips nacen sin
  // selección; si no se elige, el payload lleva null (la
  // ficha ya pinta «—» para el sexo sin dato).
  String _sexo = '';
  String _periodo = 'mensual';
  int _meses = 1;
  List<TipoPago> _tiposCustom = [];
  TipoPago? _tipoCustomSel;
  // v1.3.9 (Bug 2): método de pago del período inicial (antes hardcodeado a 'efectivo').
  String _metodoPago = 'efectivo';
  // 1.35 (CAMPO-8): fecha de inicio elegida («Comenzó el»),
  // 'AAAA-MM-DD'. null = sin excepción: el inicio es HOY
  // y el pago se asienta hoy (el defecto que manda, por
  // decisión de Jc: la fecha distinta es la excepción).
  // Cuando se elige otra, esa fecha viaja como la
  // `fecha` de la op: el servidor asienta el pago en SU
  // día (su caja y su nómina) y la cobertura corre desde
  // ese día (la cadena canónica apila desde la fecha del
  // pago).
  String? _fechaInicioSel;

  /// La fecha de inicio efectiva de esta inscripción.
  String get _inicioIso => _fechaInicioSel ?? hoyHabanaIso();

  /// ¿Se eligió una fecha de inicio distinta de hoy?
  bool get _inicioEsExcepcion =>
      _fechaInicioSel != null && _fechaInicioSel != hoyHabanaIso();

  /// Selector «Comenzó el»: vale pasado y el día
  /// siguiente (un inicio de mañana se puede dejar
  /// asentado hoy).
  Future<void> _elegirFechaInicio() async {
    final hoy = ahoraHabana();
    final sel = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_inicioIso) ?? hoy,
      firstDate: DateTime(hoy.year - 1, hoy.month, hoy.day),
      lastDate: DateTime(hoy.year, hoy.month, hoy.day + 1),
      helpText: '¿Cuándo comenzó?',
    );
    if (sel == null || !mounted) return;
    String dos(int n) => n.toString().padLeft(2, '0');
    final iso =
        '${sel.year}-${dos(sel.month)}-${dos(sel.day)}';
    // 20×20 T5 · S04-02: retroceder MÁS ALLÁ del mes en
    // curso mueve dinero a la caja y la nómina de OTRO
    // mes: exige confirmación que lo nombre; sin ella la
    // fecha no se adopta (dentro del mes, libre como
    // siempre).
    if (inicioExigeConfirmacionRetroceso(iso, hoyHabanaIso())) {
      final ok = await DialogoApp.confirmar(
        context,
        titulo: 'Comenzó en otro mes',
        mensaje: 'El pago de esta inscripción se asentará '
            'el ${fmtFecha(iso)}: entrará en la CAJA y en '
            'la NÓMINA de ese día, no en las de hoy. '
            '¿Usar esa fecha de inicio?',
        aceptar: 'Sí, usar esa fecha',
        cancelar: 'Volver a hoy',
        icono: Icons.history_rounded,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _fechaInicioSel = iso);
  }
  File? _foto;

  // 1.50 (A6d-26): true mientras encolarFoto copia la foto
  // a la cola — en esa ventana ni dispose ni «Quitar foto»
  // pueden borrar el original.
  // 20×20 T3 · S04-06: la protección de copia es un
  // CONTADOR con dueño, no un bool: llamadas solapadas
  // ya no liberan la protección con otra copia en
  // curso, y un dispose durante la copia deja el
  // borrado PEDIDO — lo ejecuta la última copia al
  // terminar, no «para siempre» diferido.
  int _fotosCopiando = 0;
  bool _borrarFotoAlTerminarCopia = false;
  File? _fotoPendienteDeBorrar;
  bool _guardando = false;
  // 1.36 H-B2 (136-696): el spinner del botón solo tras
  // CONFIRMAR (tras el diálogo de resumen): _guardando es
  // la guarda anti-doble-toque desde el primer toque
  // (Argón lote 4, bloqueante) y cubre también los
  // diálogos previos, donde el botón no debe fingir que
  // ya está guardando.
  bool _confirmandoGuardado = false;
  // 1.36 (136-689): identidad del intento de guardado. La
  // op de inscripción y la foto se encolan en dos pasos: si
  // el segundo falla (disco, compresión), el usuario
  // reintenta desde esta misma pantalla — y el reintento NO
  // puede generar otra op de inscripción para la misma
  // persona o el servidor la inscribe dos veces. El intento
  // vive en el State: opUuid + huella del payload + si la
  // op ya entró en la cola. Con el MISMO payload se reutiliza
  // el uuid y solo se reintenta lo que falta (la foto); con
  // un payload DISTINTO (el usuario corrigió los datos tras
  // el fallo) nace un intento nuevo. Al completar, se limpia.
  String? _opUuidIntento;

  // 1.50 (A6d-25): el Future de la restauración del intento
  // — el guardado lo ESPERA antes de generar un uuid nuevo:
  // sin esto, un guardado rápido pisaba el intento en curso
  // que la restauración aún no había traído.
  Future<void>? _restauracionIntento;
  String? _payloadIntentoJson;
  bool _opIntentoEncolada = false;
  String? _opUuidCasaIntento;
  String? _payloadCasaIntentoJson;
  bool _opCasaEncolada = false;
  bool _esMenor = false;
  // v1.5.0 (Bloque G): aviso de fecha de carnet imposible (no bloquea).
  bool _carnetFechaInvalida = false;
  bool _carnetPareceTelefono = false;
  // v1.4.0 Paso 2 (propuesta 11): crear acceso a la app de clientes al
  // inscribir. El servidor lo genera tras sincronizar y el PIN le llega
  // a Jc por Telegram (el cliente aún no existe en la nube al guardar).
  bool _crearAccesoApp = false;
  // 1.25 T19: validación en vivo — error bajo el campo y
  // foco al primer error al guardar (antes todo era un
  // aviso suelto al final, de uno en uno y sin señalar).
  final _focoNombre = FocusNode();
  final _focoTelefono = FocusNode();
  final _focoCarnet = FocusNode();
  String? _errNombre;
  String? _errTelefono;
  String? _errCarnet;
  // 20×20 T3 · S04-10: error PERSISTENTE del área de
  // período/tarifa — los bloqueos de tarifa de menor,
  // personalizado y tipo ya no viven solo en un Snack
  // pasajero: quedan escritos junto al selector, nombrando
  // la pieza que falta, hasta que el período cambia o un
  // nuevo intento de guardar los reevalúa.
  String? _errPeriodo;

  void _fijarError(String campo, String? error) {
    setState(() {
      switch (campo) {
        case 'nombre':
          _errNombre = error;
        case 'telefono':
          _errTelefono = error;
        case 'carnet':
          _errCarnet = error;
      }
    });
    if (error != null) {
      final foco = switch (campo) {
        'nombre' => _focoNombre,
        'telefono' => _focoTelefono,
        _ => _focoCarnet,
      };
      foco.requestFocus();
      // 1.36 H-B2 (136-696): el campo con error se trae a
      // la vista (el formulario es largo: el foco sin
      // scroll dejaba el error fuera de pantalla).
      final ctxFoco = foco.context;
      if (ctxFoco != null) {
        Scrollable.ensureVisible(ctxFoco,
            duration: AppMovimiento.larga,
            curve: AppMovimiento.curvaSuave,
            alignment: 0.2);
      }
    }
  }
  // v1.7.0: inscribir directamente como Cuenta a la Casa (solo
  // dueño; el servidor revalida que el actor sea admin).
  bool _cuentaCasa = false;
  // 1.36 H-B2 (136-694): la confirmación de la Casa en
  // curso — el switch se deshabilita mientras el diálogo
  // está abierto (un segundo toque apilaba dos diálogos).
  bool _confirmandoCasa = false;
  // 1.32 (Disparador 2B): la caché LOCAL de invitados, leída
  // una vez al abrir (LocalDb meta; jamás red al teclear —
  // Compuerta 2). La coincidencia se calcula en build con la
  // función pura del servicio.
  List<InvitadoResumen> _cacheInvitados2B = const [];
  double _precioMenorVal = 1500;
  // 1.36 H-B2 (136-695): la tarifa del menor está
  // «cargando» hasta que llega la real (antes el selector
  // enseñaba 1500 como si fuera la vigente).
  bool _precioMenorCargado = false;
  // 20×20 T3 · S04-10: el FALLO de carga de la tarifa de
  // menor también es un estado visible del formulario (el
  // chip decía «cargando…» para siempre y el bloqueo solo
  // se descubría en el Snack de guardar).
  bool _precioMenorFallo = false;
  // 136-695: la carga de tipos personalizados falló —
  // se avisa con reintento en la sección de membresía.
  bool _errorTipos = false;

  @override
  void initState() {
    super.initState();
    _preciosFut = _precios();
    // P-GES-06 (B06-P5): recuperar el intento de inscripción
    // persistido (si la app murió o la pantalla se cerró con
    // un intento a medias, el reintento continúa ESE intento
    // con su mismo uuid en vez de nacer otro alta).
    _restauracionIntento = _restaurarIntentoInscripcion();
    // 1.25 T61 + SL-3 (G02-1): la barra de pasos y el resumen
    // en vivo (T60) se refrescan al teclear nombre/teléfono/
    // días/monto. 1.49 (A6d-01): ya NO con un setState global
    // por tecla (reconstruía TODO el formulario, con su
    // FutureBuilder y su Image.file, por cada pulsación):
    // los únicos sitios que leen esos controladores al
    // pintar —la línea de progreso, el resumen en vivo y el
    // aviso de invitado por teléfono— se suscriben ellos
    // mismos con ListenableBuilder (ver build).
    _carnet.addListener(_actualizarEsMenor);
    // Q5 (cola 1.20): el aviso «parece teléfono» depende de
    // AMBOS campos: también se recalcula al teclear el
    // teléfono.
    _telefono.addListener(_actualizarEsMenor);
    // 1.50 (B4a-04): pre-llenado desde Buscar (sin
    // conversión: la conversión manda si viniera).
    if (widget.conversion == null) {
      if ((widget.nombreInicial ?? '').trim().isNotEmpty) {
        _nombre.text = widget.nombreInicial!.trim();
      }
      if ((widget.telefonoInicial ?? '').trim().isNotEmpty) {
        _telefono.text = widget.telefonoInicial!.trim();
      }
    }
    // v1.5.0 (Bloque G): pre-llenado de la conversión de invitado.
    final conv = widget.conversion;
    if (conv != null) {
      _nombre.text = conv.nombre;
      _telefono.text = conv.telefono;
      // Ronda 3-9 #9: el carnet real del invitado manda si es
      // válido; si no, se usa el derivado de su fecha de
      // nacimiento; sin derivado, queda el real para corregir.
      final carnet = (conv.carnet != null &&
              validarCarnetInvitado11(conv.carnet))
          ? conv.carnet
          : (conv.carnetSugerido ?? conv.carnet);
      if (carnet != null) _carnet.text = carnet;
    }
    // 1.32 (Compuerta 5): la foto recuperada entra por la
    // misma ranura que la del selector.
    if (widget.fotoInicial != null) _foto = widget.fotoInicial;
    _cargarCacheInvitados2B();
    _cargarPrecioMenor();
    _cargarTiposCustom();
  }

  /// 1.32 (Disparador 2B): lee la caché local de invitados
  /// una sola vez. Si nunca se abrió Invitados, la caché no
  /// existe y el disparador simplemente no se ofrece.
  Future<void> _cargarCacheInvitados2B() async {
    try {
      final cache = await InvitadosService().leerCacheInvitados();
      if (!mounted || cache == null) return;
      setState(() => _cacheInvitados2B = cache.lista);
    } catch (e) {
      // 1.36 H-B2 (136-692): sin caché no hay aviso de
      // duplicado por teléfono — el fallo queda en bitácora.
      AppLog.error('inscribir', 'cache_invitados_fallo', d: '$e');
    }
  }

  /// v1.3.9: cargar tipos de pago personalizados (ej. "Oferta 50%").
  /// 1.39 (G2-02): los tipos personalizados los asigna Jc a
  /// mano (regla de la «Oferta 50%»): solo el DUEÑO los ve al
  /// inscribir. Un entrenador ni los carga — el selector solo
  /// le ofrece los períodos estándar.
  Future<void> _cargarTiposCustom() async {
    if (!AuthService().isOwner) {
      if (mounted) {
        setState(() {
          _tiposCustom = [];
          _errorTipos = false;
        });
      }
      return;
    }
    try {
      final tipos = await getTiposPago();
      // Filtrar los que no son los estándar (semanal, quincenal, mensual, menores)
      final custom = tipos
          .where((t) =>
              t.activo &&
              !['semanal', 'quincenal', 'mensual', 'menores']
                  .contains(t.id))
          .toList();
      if (mounted) {
        setState(() {
          _tiposCustom = custom;
          _errorTipos = false;
        });
      }
    } catch (e) {
      // 136-695: sin tipos personalizados el selector solo
      // ofrece los estándar — se avisa con reintento.
      AppLog.error('inscribir', 'tipos_custom_fallo', d: '$e');
      if (mounted) setState(() => _errorTipos = true);
    }
  }

  Future<void> _cargarPrecioMenor() async {
    // 1.36 H-B2 (136-693): con red de seguridad — un fallo
    // aquí era una excepción async sin dueño y la tarifa
    // del menor quedaba en su valor inicial sin avisar.
    try {
      final p = await precioMenor();
      if (mounted) {
        setState(() {
          _precioMenorVal = p;
          _precioMenorCargado = true;
          _precioMenorFallo = false;
        });
      }
    } catch (e) {
      AppLog.error('inscribir', 'precio_menor_fallo', d: '$e');
      // 20×20 T3 · S04-10: el fallo queda PINTADO en el
      // formulario (chip de menor y selector), no solo en
      // la bitácora; el guardado reintenta la carga.
      if (mounted) setState(() => _precioMenorFallo = true);
    }
  }

  void _actualizarEsMenor() {
    // 1.36 H-B2 (136-692): la validación EN VIVO trabaja
    // sobre los dígitos sanitizados, igual que el guardado
    // (YB-CLI-10): con espacios/guiones tecleados, las
    // funciones sobre el texto crudo daban otro veredicto
    // que el guardado. Y un error de carnet ya fijado se
    // limpia en vivo cuando el carnet queda válido (o
    // vacío), no solo al reintentar el guardado.
    final digitos = _carnet.text.replaceAll(reNoDigitosInscripcion, '');
    final esMenorVal = esMenor(digitos);
    final fechaInvalida = carnetFechaInvalida(digitos);
    final pareceTel = carnetPareceTelefono(digitos,
        telefono: _telefono.text);
    final carnetYaValido =
        digitos.isEmpty || validarCarnet(digitos);
    if (esMenorVal != _esMenor ||
        fechaInvalida != _carnetFechaInvalida ||
        pareceTel != _carnetPareceTelefono ||
        (_errCarnet != null && carnetYaValido)) {
      setState(() {
        _esMenor = esMenorVal;
        _carnetFechaInvalida = fechaInvalida;
        _carnetPareceTelefono = pareceTel;
        if (carnetYaValido) _errCarnet = null;
      });
    }
  }

  @override
  void dispose() {
    _carnet.removeListener(_actualizarEsMenor);
    _telefono.removeListener(_actualizarEsMenor);
    _focoNombre.dispose();
    _focoTelefono.dispose();
    _focoCarnet.dispose();
    _nombre.dispose();
    _telefono.dispose();
    _carnet.dispose();
    _dias.dispose();
    _monto.dispose();
    _notas.dispose();
    // Pasada 2 de Argón (1.20): foto tomada y nunca entregada
    // (se canceló el diálogo o se salió con Atrás) → borrar el
    // archivo.
    // Argón Estadísticas (extra): el original TAMBIÉN se
    // borra cuando la inscripción SÍ se completó — verificado
    // que nadie lo lee después: encolarFoto ya copió sus
    // variantes a la cola de fotos (documents/fotos/) antes
    // de que _guardarAhora marcara completada, y el foto_path
    // de ops_queue no tiene lectores en la app. Sin este
    // borrado, cada inscripción con foto dejaba el original
    // del picker ocupando espacio para siempre.
    final foto = _foto;
    // 1.50 (A6d-26): si encolarFoto aún está copiando la
    // foto a la cola, el borrado se DIFIERE (no se ejecuta):
    // borrar el original a mitad de copia dejaba la
    // inscripción sin foto.
    // S04-06: el diferido tiene dueño — la última copia
    // en curso lo ejecuta al terminar (ver
    // _encolarFotoSegura); ya no queda diferido «para
    // siempre» si la pantalla muere copiando.
    if (foto != null) {
      if (_fotosCopiando == 0) {
        // Borrado en segundo plano: dispose no puede esperar.
        foto.delete().catchError((_) => foto);
      } else {
        _borrarFotoAlTerminarCopia = true;
        _fotoPendienteDeBorrar = foto;
      }
    }
    super.dispose();
  }

  /// 1.50 (A6d-26): encolarFoto marcando la ventana de
  /// copia — mientras corre, el original no se borra
  /// (dispose y «Quitar foto» lo respetan); la bandera se
  /// libera en finally, haya ido bien o mal.
  Future<void> _encolarFotoSegura({
    required String opUuid,
    required String rutaOriginal,
  }) async {
    _fotosCopiando++;
    try {
      await FotosColaService.instance.encolarFoto(
        opUuid: opUuid,
        rutaOriginal: rutaOriginal,
      );
    } finally {
      _fotosCopiando--;
      // S04-06: si el dispose pidió el borrado durante
      // la copia, la ÚLTIMA copia en curso lo ejecuta.
      if (_fotosCopiando == 0 && _borrarFotoAlTerminarCopia) {
        _borrarFotoAlTerminarCopia = false;
        final pendiente = _fotoPendienteDeBorrar;
        _fotoPendienteDeBorrar = null;
        if (pendiente != null) {
          pendiente.delete().catchError((_) => pendiente);
        }
      }
    }
  }

  Future<void> _tomarFoto(ImageSource origen) async {
    // 1.29 (fijo de campo): el flujo vive en el helper compartido
    // elegirFotoEditada — antes esta copia no tenía try/catch y un
    // error del selector (already_active por una petición colgada)
    // mataba el toque en silencio, sin cámara ni editor.
    // 1.32 (Compuerta 5): la petición registra su contexto
    // (flujo de inscripción; el cliente aún no existe, sin
    // entidad) para el gancho de rehidratación.
    final editada = await elegirFotoEditada(context, origen,
        flujoFoto: 'inscribir');
    if (editada == null) return; // cancelado o error ya anunciado
    if (!mounted) {
      try {
        await editada.delete();
      } catch (_) {}
      return;
    }
    // Argón #7A-5: sin huérfanos: la foto anterior sustituida se
    // borra.
    final anterior = _foto;
    if (anterior != null && anterior.path != editada.path) {
      try {
        await anterior.delete();
      } catch (_) {}
    }
    // 20×20 T3 · S04-04: tras el await del borrado se
    // REVALIDA mounted antes del setState — si la
    // pantalla murió durante el borrado, la editada se
    // borra también (no queda huérfana ni hay setState
    // tras dispose ni doble borrado).
    if (!mounted) {
      try {
        await editada.delete();
      } catch (_) {}
      return;
    }
    setState(() => _foto = editada);
  }

  /// 20×20 T5 · S04-05: precio del mapa o PrecioNoDisponible
  /// — fuera los null-asserts que podían reventar el build y
  /// fuera todo 0 por defecto en silencio: si falta la clave,
  /// el guardado ya bloquea por la misma vía (_precios).
  double _precioMapa(Map<String, double> precios, String clave) {
    final v = precios[clave];
    if (v == null || !v.isFinite || v <= 0) {
      throw PrecioNoDisponible(clave);
    }
    return v;
  }

  double _montoPeriodo(Map<String, double> precios) {
    if (_periodo == 'semanal') return _precioMapa(precios, 'semanal');
    if (_periodo == 'quincenal') {
      return _precioMapa(precios, 'quincenal');
    }
    // v1.3.9: tipo de pago personalizado (ej. "Oferta 50%")
    if (_periodo.startsWith('tipo:')) {
      return _tipoCustomSel?.monto ?? 0;
    }
    if (_periodo == 'personalizado') {
      // Autoauditoría 1.22 #2 (clase N-2): NaN no es <= 0 y
      // pasaba la validación de «días y monto válidos» hasta el
      // payload de la inscripción (JSON no codifica NaN).
      // 1.39 (G2-04): parseo de la casa (parseMontoEditable):
      // «1.500» son mil quinientos (punto de miles), no 1,5;
      // lo ilegible cae a 0 y el guardado lo rechaza con el
      // aviso «Indica días y monto válidos» — no pasa en
      // silencio.
      final v = parseMontoEditable(_monto.text);
      return v ?? 0;
    }
    // v1.2.2: menores pagan precio reducido
    // v1.3.9 (Bug 2, Argón): respetar el método de pago elegido —
    // la tarifa por transferencia difiere del efectivo.
    final precioMensual = _esMenor
        ? _precioMenorVal
        : (_metodoPago == 'transferencia'
            ? _precioMapa(precios, 'transfer')
            : _precioMapa(precios, 'mensual'));
    return precioMensual * _meses;
  }

  /// 1.36 H-C2 (136-690): ÚNICO cálculo del «válido
  /// hasta» de la inscripción — el resumen en vivo y el
  /// diálogo de confirmación salen de aquí (antes el
  /// resumen sumaba con sumarDiasIso y la confirmación
  /// con previewHastaDias: dos vías para el mismo dato).
  String _validoHastaInscripcion(int dias, {String? desdeIso}) =>
      previewHastaDias(null, dias, fechaPago: desdeIso ?? _inicioIso);

  int _diasPeriodo() {
    if (_periodo == 'semanal') return 7;
    if (_periodo == 'quincenal') return 15;
    // v1.3.9: tipo personalizado usa sus días configurados
    if (_periodo.startsWith('tipo:')) {
      return _tipoCustomSel?.dias ?? 30;
    }
    if (_periodo == 'personalizado') {
      return int.tryParse(_dias.text.trim()) ?? 0;
    }
    return 30 * _meses;
  }

  /// 1.25 T60: la línea-resumen anclada sobre el botón de
  /// guardar. En Casa no hay cobro: la línea lo dice en
  /// dorado. El vencimiento se calcula con los días del
  /// período elegido, como hará el guardado.
  Widget _resumenEnVivo() {
    if (_cuentaCasa) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.sm),
        decoration: BoxDecoration(
          color: AppColores.casaFondo,
          borderRadius: BorderRadius.circular(AppRadio.md),
        ),
        // 1.36 H-B2 (136-697): el resumen en modo Casa con
        // su color de texto propio (casaTexto).
        child: Text('Cuenta a la Casa · sin cobro',
            style: AppTexto.secundario
                .copyWith(color: AppColores.casaTexto),
            textAlign: TextAlign.center),
      );
    }
    return FutureBuilder<Map<String, double>>(
      future: _preciosFut,
      builder: (ctx, snap) {
        // 1.50 (A6d-22): con error en los precios el resumen
        // lo DICE — antes pintaba los de referencia como si
        // fueran los vigentes.
        if (snap.hasError) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              color: AppColores.alertaSuperficie(context),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Text(
                'Precios no disponibles: no se pudo cargar la '
                'tarifa vigente.',
                style: AppTexto.secundario.copyWith(
                    color: AppColores.errorTexto(context)),
                textAlign: TextAlign.center),
          );
        }
        // 20×20 T5 · S04-01/S04-25: sin datos aún no se
        // pinta NINGUNA cifra (antes salía el mapa de
        // referencia como si fuera el importe vigente).
        if (snap.data == null) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              color: AppColores.superficieHundida(context),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Text('Cargando precios vigentes…',
                style: AppTexto.secundario,
                textAlign: TextAlign.center),
          );
        }
        final pr = snap.data!;
        // 20×20 T5 · S04-03: con la tarifa de menor aún sin
        // cargar (su valor de arranque NO es el vigente), el
        // resumen no pinta cifra de la mensualidad de menor:
        // dice cargando o el fallo, como el chip y el
        // selector (S04-10); el guardado ya bloquea sin ella.
        if (_esMenor &&
            !_precioMenorCargado &&
            (_periodo == 'mensual' ||
                _periodo.startsWith('mensual:'))) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.md, vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              color: _precioMenorFallo
                  ? AppColores.alertaSuperficie(context)
                  : AppColores.superficieHundida(context),
              borderRadius: BorderRadius.circular(AppRadio.md),
            ),
            child: Text(
                _precioMenorFallo
                    ? 'Tarifa de menor no disponible: no se '
                        'puede inscribir todavía'
                    : 'Cargando tarifa de menor…',
                style: AppTexto.secundario.copyWith(
                    color: _precioMenorFallo
                        ? AppColores.errorTexto(context)
                        : null),
                textAlign: TextAlign.center),
          );
        }
        final dias = _diasPeriodo();
        // 1.35 (CAMPO-8): el vencimiento corre desde la
        // fecha de inicio efectiva (hoy salvo excepción
        // elegida), como hará el guardado.
        // 1.36 H-C2 (136-690): por la ÚNICA función de la
        // pantalla (_validoHastaInscripcion), la misma del
        // diálogo de confirmación.
        final vence = dias <= 0
            ? null
            : fmtFecha(_validoHastaInscripcion(dias));
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md, vertical: AppEspacio.sm),
          decoration: BoxDecoration(
            color: AppColores.naranja.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppRadio.md),
          ),
          // 1.36 H-B2 (136-696): el resumen cruza al
          // cambiar período/método/monto, no salta.
          child: AnimatedSwitcher(
            duration: AppMovimiento.corta,
            // 1.48 (F2A-09): la cifra de dinero es la HÉROE
            // del resumen — su propia línea en grande; el
            // período, el método y el vencimiento van en la
            // línea secundaria, no todo en un único texto
            // secundario al mismo peso.
            child: Column(
              key: ValueKey(
                  '${_etiquetaPeriodo()}|${_montoPeriodo(pr)}|$_metodoPago|$_inicioIso|$vence'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${fmtMonto(_montoPeriodo(pr))} CUP',
                  style: AppTexto.titulo,
                  textAlign: TextAlign.center,
                ),
                Text(
                  '${_etiquetaPeriodo()} · '
                  '${_metodoPago == 'transferencia' ? 'Transferencia' : 'Efectivo'}'
                  '${_inicioEsExcepcion ? ' · comenzó el ${fmtFecha(_inicioIso)}' : ''}'
                  '${vence != null ? ' · vence el $vence' : ''}',
                  style: AppTexto.secundario,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _etiquetaPeriodo() {
    if (_periodo == 'semanal') return 'Semana';
    if (_periodo == 'quincenal') return 'Quincena';
    // Argón #7A-1: el tipo personalizado muestra su nombre, no los
    // meses residuales de una selección mensual anterior.
    if (_periodo.startsWith('tipo:')) {
      return _tipoCustomSel?.nombre ?? 'Personalizado';
    }
    if (_periodo == 'personalizado') {
      return '${_dias.text.trim()} días (personalizado)';
    }
    return '$_meses mes${_meses == 1 ? '' : 'es'}';
  }

  /// P-GES-06 (B06-P5): trae el intento persistido a los
  /// campos del State (el guardado lo persiste ANTES de
  /// encolar; ver _guardarAhora).
  Future<void> _restaurarIntentoInscripcion() async {
    try {
      final intento = await LocalDb.instance.leerIntentoInscripcion();
      if (intento != null && mounted) {
        _opUuidIntento = intento.opUuid;
        _payloadIntentoJson = intento.payloadJson;
        _opIntentoEncolada = intento.encolada;
      }
      // 1.49 (A6d-24): el intento Casa persistido se
      // restaura en SUS campos — un reintento tras la
      // muerte de la app reutiliza el mismo uuid y no
      // duplica la Cuenta a la Casa.
      final intentoCasa =
          await LocalDb.instance.leerIntentoInscripcionCasa();
      if (intentoCasa != null && mounted) {
        _opUuidCasaIntento = intentoCasa.opUuid;
        _payloadCasaIntentoJson = intentoCasa.payloadJson;
        _opCasaEncolada = intentoCasa.encolada;
      }
    } catch (e) {
      // Sin intento legible se empieza de cero, como
      // siempre — pero el fallo ya no es mudo (A6d-25).
      AppLog.error('inscribir', 'restaurar_intento_fallo', d: '$e');
    }
  }

  Future<void> _guardar() async {
    // 1.50 (A6d-21): la bandera se activa ANTES del await
    // del permiso — el comentario de Argón ya afirmaba ese
    // orden, pero el código pedía el permiso primero y la
    // ventana del doble toque seguía abierta durante ese
    // await (que puede refrescar por red).
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      // 1.24 Bloque 3: sin can_inscribir_clientes, aviso al tocar
      // y no se abre el flujo de guardado (el servidor rebotaría
      // la op con PERMISO_DENEGADO tras inscribir «de mentira»).
      if (!await permisoOperativoOkConRefresco(
          context, () => PermisosEntrenador().canInscribirClientes, 'inscribir clientes')) {
        return;
      }
      await _guardarAhora();
    } on PrecioNoDisponible catch (e) {
      // 1.50 (A6d-22): sin tarifa vigente NO se inscribe —
      // el error se dice con su causa y queda en la
      // bitácora (antes la excepción de _precios() moría
      // sin capturar en _guardarAhora: ni alta ni mensaje).
      // 20×20 T3 · S04-10: además queda PERSISTENTE en el
      // área de período, no solo en el Snack.
      AppLog.error('inscribir', 'precio_no_disponible', d: '$e');
      if (mounted) {
        setState(() => _errPeriodo = '$e');
        mostrarSnack(context, '$e',
            significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _guardarAhora() async {
    final nombre = _nombre.text.trim();
    if (nombre.isEmpty) {
      _fijarError('nombre', 'Escribe el nombre');
      return;
    }
    // 1.39 (G-G-02): con sesión del banco, la inscripción
    // solo puede crear clientes DEL banco: el nombre debe
    // empezar por «Prueba Banco» o no se encola — una
    // corrida no puede ni crear un cliente con nombre
    // real. El aviso va al campo, como el de nombre vacío.
    // Este es el único punto de encolado (también de la
    // conversión de invitado), así que la guarda cubre
    // todo alta nueva de esta pantalla.
    if (AuthService().esSesionBanco &&
        !esNombreClienteBanco(nombre)) {
      _fijarError('nombre',
          'Cuenta de prueba: el nombre debe empezar por '
          '«Prueba Banco»');
      return;
    }
    // 1.29 (FB-07): lo tecleado o PEGADO se sanitiza a los 8
    // dígitos limpios ANTES de validar y de cualquier payload
    // («+53 5819 1577» y «5819 1577» acaban guardando
    // 58191577; el 53 nunca se almacena: es solo para enlaces
    // wa.me y la UI). Lo que no sanitiza a un móvil válido se
    // rechaza con el aviso de siempre.
    // P-GES-36: la validación del teléfono sale de la tubería
    // única compartida (validarInscripcion); el carnet NO entra
    // como error bloqueante en esa validación, por diseño.
    final valTel = validarInscripcion(
        nombre: nombre, telefono: _telefono.text, carnet: _carnet.text);
    if (valTel.erroresPorCampo['telefono'] != null) {
      _fijarError('telefono', valTel.erroresPorCampo['telefono']);
      return;
    }
    final telCrudo = _telefono.text.trim();
    final tel =
        telCrudo.isEmpty ? '' : (sanitizarTelefono(telCrudo) ?? '');
    if (telCrudo.isNotEmpty && tel.isEmpty) {
      _fijarError(
          'telefono', 'Teléfono inválido: 8 dígitos empezando con 5 o 6');
      return;
    }
    // Argón lote 4 MEDIO: con 'crear acceso' activo, el subtítulo
    // exige teléfono de 8 dígitos, pero se podía inscribir con
    // telefono null y el servidor fallaba en silencio al crear la
    // cuenta. Se exige aquí, antes de cualquier await.
    if (_crearAccesoApp && !validarTelefono(tel)) {
      _fijarError('telefono',
          'Para crear el acceso de la app hace falta un teléfono válido de 8 dígitos.');
      return;
    }
    // Yunque B (YB-CLI-10): el carnet se guarda LIMPIO de
    // no-dígitos (el texto crudo — «950220 12345» — llegaba
    // tal cual al payload y a clientes.carnet). El aviso de
    // fecha dudosa trabaja sobre los dígitos, que es lo que
    // esa función ya hacía por dentro. El FORMATO no se
    // comprueba: nunca bloquea una inscripción (1.37.1,
    // rectificación de Jc 2026-11-20; ver validarCarnet).
    final carnet = _carnet.text.replaceAll(reNoDigitosInscripcion, '');
    // Argón lote 4 MEDIO: la fecha inválida solo avisaba en la UI y
    // pasaba en silencio. Decisión de Jc 2026-10-22: NO bloquear
    // (un tecleo invertido no puede impedir inscribir); se pide
    // confirmación explícita para que no pase inadvertido.
    if (carnet.isNotEmpty && carnetFechaInvalida(carnet)) {
      final seguir = await DialogoApp.confirmar(
        context,
        titulo: 'Fecha del carnet dudosa',
        mensaje:
            'Los 6 primeros dígitos del carnet no forman una fecha '
            'real (ej. mes 23). Puede ser día/mes invertidos. '
            '¿Guardarlo así de todos modos?',
        aceptar: 'Guardar así',
        icono: Icons.warning_amber_rounded,
      );
      if (seguir != true) return;
      if (!mounted) return;
    }
    // Argón #7A-2: el precio de menor no puede depender de la carga
    // lanzada sin await en initState; refrescarlo antes de calcular.
    await _cargarPrecioMenor();
    final precios0 = await _precios();
    if (!mounted) return;
    // 20×20 T3 · S04-10: cada intento reevalúa los
    // bloqueos de período desde cero.
    if (_errPeriodo != null) setState(() => _errPeriodo = null);
    // 1.49 (A6d-23 · CRÍTICA): si tras el refresco la
    // tarifa de menores SIGUE sin cargar, _precioMenorVal
    // conserva el 1500 con el que nace y la mensualidad
    // del menor se cobraría a un precio inventado (el
    // payload asienta 'precio_aplicado' con ese monto).
    // Se bloquea el guardado y se dice — la misma regla
    // de P-GES-02: sin precio vigente no hay cobro.
    if (!_cuentaCasa &&
        _esMenor &&
        _periodo == 'mensual' &&
        !_precioMenorCargado) {
      // 20×20 T3 · S04-10: el bloqueo queda persistente
      // junto al selector (y el chip de menor ya lo nombra
      // en el carnet); fuera el Snack como única señal.
      setState(() => _errPeriodo =
          'La tarifa de menores no se pudo cargar: no se '
          'inscribe con un precio inventado. Revisa la '
          'conexión y vuelve a intentarlo.');
      return;
    }
    if (!_cuentaCasa &&
        _periodo == 'personalizado' &&
        (_diasPeriodo() <= 0 || _montoPeriodo(precios0) <= 0)) {
      // 20×20 T3 · S04-10: persistente, nombrando las dos
      // piezas del período personalizado.
      setState(() => _errPeriodo =
          'Indica días y monto válidos para el período '
          'personalizado.');
      return;
    }
    // 1.39 (G2-02): un período «tipo:» sin tipo elegido (o con
    // monto/días en cero) NO se guarda: sin esta guarda el alta
    // salía de 30 días a 0 CUP (el monto de un tipo sin
    // selección es 0 por defecto). Es la red del guardado; la
    // visibilidad por rol vive en _cargarTiposCustom.
    if (!_cuentaCasa &&
        _periodo.startsWith('tipo:') &&
        !tipoCustomListoParaGuardar(
          haySeleccion: _tipoCustomSel != null,
          dias: _diasPeriodo(),
          monto: _montoPeriodo(precios0),
        )) {
      // 20×20 T3 · S04-10: persistente junto al selector.
      setState(() => _errPeriodo =
          'Elige el tipo de pago personalizado antes de '
          'guardar.');
      return;
    }

    // Anti-duplicado: el carnet no se repite (bloqueo) — Yunque
    // 1.37 (E-02): sobre el valor COMPLETO, 6 u 11 dígitos,
    // como manda el contrato aprobado y el servidor en vivo
    // (antes solo bloqueaba el de 11 y el de 6 rebotaba en
    // sync). Sin carnet, aviso por nombre parecido pero se
    // permite.
    final dups = await posiblesDuplicados(
        nombre: nombre,
        carnet: carnet.isEmpty ? null : carnet,
        telefono: tel.isEmpty ? null : tel,
        incluirNoActivos: true);
    // A6d-15: el carnet ya viene limpio de no-digitos de
    // arriba: re-sanitizarlo era un paseo identico.
    final carnetDigitos = carnet;
    final carnetDuplicado =
        carnetBloqueaInscripcion(carnetDigitos, dups);
    if (carnetDuplicado && mounted) {
      final dueno = dups.firstWhere(
          (d) => d['_motivo'] == 'mismo carnet');
      await showDialog<void>(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: 'Carnet duplicado',
          iconoTitulo: Icons.badge_rounded,
          contenido: Text(
              'El carnet $carnet ya pertenece a "${dueno['nombre']}"'
              '${coletillaEstadoDuplicado(dueno)}.\n'
              'Cada carnet corresponde a un solo cliente: no se puede '
              'inscribir de nuevo.'),
          acciones: [
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.naranja,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Entendido')),
          ],
        ),
      );
      return;
    }
    if (dups.isNotEmpty && mounted) {
      final seguir = await showDialog<bool>(
        context: context,
        builder: (ctx) => DialogoApp(
          titulo: 'Posible duplicado',
          iconoTitulo: Icons.person_search_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(dups.length == 1
                  ? 'Ya existe un cliente parecido:'
                  : 'Ya existen clientes parecidos:'),
              const SizedBox(height: 8),
              for (final d in dups)
                Text('• ${d['nombre']} (${d['_motivo']}'
                    '${coletillaEstadoDuplicado(d)})'),
              const SizedBox(height: 8),
              const Text('¿Seguro que es un cliente nuevo?'),
            ],
          ),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Revisar')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.naranja,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Sí, es nuevo')),
          ],
        ),
      );
      if (seguir != true) return;
    }

    // Confirmación con resumen (la operación solo se crea aquí).
    // v1.7.0: una Cuenta a la Casa no cobra — confirmación simple
    // y payload SIN campos de pago: pagado_hasta nace NULL en el
    // servidor y el flag viaja como `cuenta_casa: 1` (el puente
    // rechaza la op si el actor no es admin).
    if (_cuentaCasa) {
      if (!mounted) return;
      // 1.25 T117 (F1-78): la Casa confirma con el MISMO
      // diálogo de resumen que la inscripción normal (foto,
      // carnet, teléfono, sexo), en su modo sin cobro — antes
      // era un aviso genérico sin los datos de la persona.
      final okCasa = await DialogoConfirmarInscripcion.mostrar(
        context,
        nombre: nombre,
        esCasa: true,
        sexo: _sexo == 'F'
            ? 'Femenino'
            : _sexo == 'M'
                ? 'Masculino'
                : 'Sin especificar',
        telefono: tel,
        carnet: carnet,
        fotoPath: _foto?.path,
        // 20×20 T4 · S04-13: el payload de la Casa SÍ
        // envía menor, acceso y notas — la confirmación
        // los enumera, no se confirma a ciegas.
        esMenor: _esMenor,
        crearAccesoApp: _crearAccesoApp,
        notas: _notas.text.trim(),
      );
      if (okCasa != true || !mounted) return;
      setState(() => _confirmandoGuardado = true);
      try {
        final payloadCasa = <String, dynamic>{
          'nombre': nombre,
          'sexo': _sexo.isEmpty ? null : _sexo,
          'telefono': tel.isEmpty ? null : tel,
          'carnet': carnet.isEmpty ? null : carnet,
          // Fecha de negocio en hora de La Habana (regla de la casa).
          'fecha': hoyHabanaIso(),
          if (_esMenor) 'es_menor': true,
          if (_notas.text.trim().isNotEmpty)
            'notas': _notas.text.trim(),
          'cuenta_casa': 1,
          if (_crearAccesoApp) 'crear_acceso_app': true,
        };
        // 136-689: reintento del MISMO payload = mismo uuid
        // y la op no se vuelve a encolar (solo la foto).
        // P-GES-06 (B06-P5): corrección tras encolar = mismo
        // uuid y payload de la op pendiente actualizado
        // (como el flujo normal), nunca una segunda alta.
        final payloadCasaJson = jsonEncode(payloadCasa);
        var casaCorregidaTrasEncolar = false;
        if (_opUuidCasaIntento == null) {
          _opUuidCasaIntento = const Uuid().v4();
          _payloadCasaIntentoJson = payloadCasaJson;
          _opCasaEncolada = false;
        } else if (_payloadCasaIntentoJson != payloadCasaJson) {
          if (_opCasaEncolada) {
            casaCorregidaTrasEncolar = true;
            _payloadCasaIntentoJson = payloadCasaJson;
          } else {
            _opUuidCasaIntento = const Uuid().v4();
            _payloadCasaIntentoJson = payloadCasaJson;
          }
        }
        final opUuidCasa = _opUuidCasaIntento!;
        // 1.49 (A6d-24 · CRÍTICA): el intento Casa se
        // PERSISTE antes de encolar, como el normal — en
        // memoria, una muerte de la app entre el encolado
        // y la foto dejaba el reintento con uuid nuevo y
        // la Cuenta a la Casa nacía duplicada.
        await LocalDb.instance.guardarIntentoInscripcionCasa(
          opUuid: opUuidCasa,
          payloadJson: payloadCasaJson,
          encolada: _opCasaEncolada,
        );
        if (casaCorregidaTrasEncolar) {
          await LocalDb.instance
              .actualizarPayloadOpPendiente(opUuidCasa, payloadCasa);
        } else if (!_opCasaEncolada) {
          await LocalDb.instance.queueOp(
            opUuid: opUuidCasa,
            tipo: 'inscribir',
            payload: payloadCasa,
            fotoPath: _foto?.path,
          );
          _opCasaEncolada = true;
          await LocalDb.instance.guardarIntentoInscripcionCasa(
            opUuid: opUuidCasa,
            payloadJson: payloadCasaJson,
            encolada: true,
          );
        }
        if (_foto?.path != null) {
          await _encolarFotoSegura(
            opUuid: opUuidCasa,
            rutaOriginal: _foto!.path,
          );
        }
        // Guardado completo: el intento se cierra
        // (también el persistido).
        _opUuidCasaIntento = null;
        _payloadCasaIntentoJson = null;
        _opCasaEncolada = false;
        await LocalDb.instance.borrarIntentoInscripcionCasa();
        if (!mounted) return;
        // 1.35 (UI-02): la inscripción guardada se siente.
        Tacto.confirmacion();
        mostrarSnack(context, 'Cuenta a la Casa guardada (se sincronizará)', significado: SignificadoChip.exito);
        Navigator.of(context).pop();
        SyncEngine.instance.push();
      } catch (e) {
        if (!mounted) return;
        AppLog.error('inscribir', 'guardar_casa_fallo', d: '$e');
        mostrarSnack(context, 'Error: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      } finally {
        if (mounted) {
          setState(() {
            _guardando = false;
            _confirmandoGuardado = false;
          });
        }
      }
      return;
    }
    // 1.50 A6d-03 (CONSERVAR): la RELECTURA FINAL de
    // _precios() justo antes de confirmar se MANTIENE
    // siempre — es la defensa de precio fresco; como mucho
    // se comparten las lecturas iniciales, nunca esta.
    final precios = await _precios();
    final monto = _montoPeriodo(precios);
    final dias = _diasPeriodo();
    // 20×20 T4 · S04-18: la fecha de inicio se captura
    // UNA vez para todo el cierre — el diálogo la anuncia
    // y el payload graba ESTA misma (antes el anuncio
    // recalculaba hoyHabanaIso() y el payload leía
    // _inicioIso: dos fuentes que divergen si el
    // formulario cruza la medianoche habanera).
    final inicioIso = _inicioIso;
    // 1.35 (CAMPO-8): la cobertura corre desde la fecha
    // de inicio efectiva (la cadena del servidor apila
    // desde la fecha del pago, que será esta misma).
    // 136-690: por la función única de la pantalla.
    final hasta = _validoHastaInscripcion(dias, desdeIso: inicioIso);
    if (!mounted) return;
    // v1.3.5: diálogo rediseñado (widget dedicado, luz verde de Argón).
    final ok = await DialogoConfirmarInscripcion.mostrar(
      context,
      nombre: nombre,
      periodoEtiqueta: _etiquetaPeriodo(),
      montoTxt: '${fmtMonto(monto)} CUP',
      // 1.25 T117 (F1-80): con varios meses, el desglose
      // «N × unitario CUP» bajo el total.
      desgloseTxt: (_periodo == 'mensual' && _meses > 1)
          ? '$_meses × ${fmtMonto(monto / _meses)} CUP'
          : null,
      metodoPago: _metodoPago,
      validoHastaTxt: fmtFecha(hasta),
      desdeTxt: _inicioEsExcepcion
          ? 'Desde el ${fmtFecha(inicioIso)}'
          : 'Desde hoy, ${fmtFecha(inicioIso)}',
      telefono: tel,
      carnet: carnet,
      fotoPath: _foto?.path,
      // 20×20 T4 · S04-13: menor, acceso y notas también
      // se confirman a la vista (van en el payload).
      esMenor: _esMenor,
      crearAccesoApp: _crearAccesoApp,
      notas: _notas.text.trim(),
    );
    if (ok != true || !mounted) return;

    setState(() => _confirmandoGuardado = true);
    try {
      String? fotoPath = _foto?.path;
      final payload = <String, dynamic>{
        'nombre': nombre,
        'sexo': _sexo.isEmpty ? null : _sexo,
        'periodo': _periodo,
        'meses': _meses,
        // Argón P1#5-parte: `dias` también cuando el periodo es
        // un tipo personalizado (`tipo:...`), no solo `personalizado`.
        if (_periodo == 'personalizado' ||
            _periodo.startsWith('tipo:')) 'dias': dias,
        // v1.3.9: guardar monto también para tipos personalizados
        // (ej. "Oferta 50%") — se usa en el cálculo del pendiente.
        if (_periodo == 'personalizado' ||
            _periodo.startsWith('tipo:'))
          'monto': monto,
        'telefono': tel.isEmpty ? null : tel,
        'carnet': carnet.isEmpty ? null : carnet,
        // v1.4.0 (Argón §8): fecha de negocio en hora de La Habana.
        // 1.35 (CAMPO-8): la fecha de INICIO efectiva —
        // hoy por defecto (el pago se asienta hoy); si se
        // eligió otra en «Comenzó el», el servidor asienta
        // el pago en ese día y la cobertura corre desde él.
        // 20×20 T4 · S04-18: la capturada UNA vez arriba —
        // la misma que el diálogo anunció.
        'fecha': inicioIso,
        // v1.3.9 (Bug 2): método de pago elegido (antes hardcodeado a 'efectivo').
        'metodo_pago': _metodoPago,
        // v1.2.2: guardar si es menor y el precio aplicado (histórico)
        if (_esMenor) 'es_menor': true,
        // Argón P1#5-parte: tipo mensual de menor.
        if (_esMenor && _periodo == 'mensual') 'tipo_id': 'menores',
        'precio_aplicado': monto,
        // v1.4.0 Paso 2 (propuesta 11): el puente genera el acceso a
        // la app de clientes tras aplicar la inscripción.
        if (_crearAccesoApp) 'crear_acceso_app': true,
        if (_notas.text.trim().isNotEmpty)
          'notas': _notas.text.trim(),
        // v1.5.0 (Bloque G): conversión de invitado — el servidor
        // (Bloque B) verifica las medidas contra el detalle
        // autoritativo de ESTE invitado antes de importarlas.
        if (widget.conversion != null)
          'invitado_id': widget.conversion!.invitadoId,
        if (widget.conversion != null)
          'conversion_uuid': widget.conversion!.conversionUuid,
        // 1.35 (corrección E3, C10-01): si la conversión
        // nació sin conexión, la op lo declara: es la única
        // forma de que una reconstrucción del registro local
        // desde la cola conserve la marca `nacidaOffline`
        // (el servidor ignora la clave; no es de su contrato).
        if (widget.conversion != null &&
            widget.conversion!.nacidaOffline)
          'conversion_nacida_offline': true,
        if (widget.conversion != null &&
            widget.conversion!.medidas.isNotEmpty)
          'medidas_invitado': widget.conversion!.medidasPayload,
      };
      // 1.36 (136-689): el uuid del intento se decide con el
      // payload YA construido: mismo payload que el intento
      // vivo = mismo uuid (y abajo la op no se re-encola).
      // P-GES-06 (1.48, B06-P5): si el payload CAMBIÓ pero la
      // op del intento YA está encolada (el fallo fue el paso
      // de la foto y el usuario corrigió los datos), se
      // REUTILIZA el mismo uuid y se ACTUALIZA el payload de
      // la op pendiente — antes nacía un intento nuevo y la
      // persona quedaba inscrita DOS veces. Solo si el
      // intento aún no encoló nada, un payload distinto nace
      // como intento nuevo. Y el intento se PERSISTE en
      // LocalDb ANTES de encolar (sobrevive a la pantalla y
      // a la app; se restaura en initState).
      final payloadIntentoJson = jsonEncode(payload);
      var payloadCorregidoTrasEncolar = false;
      // 1.50 (A6d-25): la restauración se ESPERA antes de
      // decidir el uuid — si aún volaba, _opUuidIntento
      // parecía null y nacía un intento nuevo pisando el
      // persistido.
      await _restauracionIntento;
      if (!mounted) return;
      if (_opUuidIntento == null) {
        _opUuidIntento = const Uuid().v4();
        _payloadIntentoJson = payloadIntentoJson;
        _opIntentoEncolada = false;
      } else if (_payloadIntentoJson != payloadIntentoJson) {
        if (_opIntentoEncolada) {
          payloadCorregidoTrasEncolar = true;
          _payloadIntentoJson = payloadIntentoJson;
        } else {
          _opUuidIntento = const Uuid().v4();
          _payloadIntentoJson = payloadIntentoJson;
        }
      }
      final opUuid = _opUuidIntento!;
      await LocalDb.instance.guardarIntentoInscripcion(
        opUuid: opUuid,
        payloadJson: payloadIntentoJson,
        encolada: _opIntentoEncolada,
      );
      if (payloadCorregidoTrasEncolar) {
        // La op sigue pendiente con el payload corregido:
        // una sola alta, con los datos buenos.
        await LocalDb.instance
            .actualizarPayloadOpPendiente(opUuid, payload);
      } else if (!_opIntentoEncolada) {
        // v1.5.0 (Bloque G, G1): en una conversión, el registro
        // local durable `opEncolada` con ESTE op_uuid se persiste
        // ANTES de encolar la op, y la op se encola con ese mismo
        // uuid: ninguna op de conversión puede quedar huérfana por
        // un cierre de la app (ver encolarInscripcionConversion).
        final conv = widget.conversion;
        if (conv != null) {
          await encolarInscripcionConversion(
            invitadoId: conv.invitadoId,
            conversionUuid: conv.conversionUuid,
            opUuid: opUuid,
            encolar: (uuid) => LocalDb.instance.queueOp(
              opUuid: uuid,
              tipo: 'inscribir',
              payload: payload,
              fotoPath: fotoPath,
            ),
          );
        } else {
          await LocalDb.instance.queueOp(
            opUuid: opUuid,
            tipo: 'inscribir',
            payload: payload,
            fotoPath: fotoPath,
          );
        }
        _opIntentoEncolada = true;
        // P-GES-06: el intento persistido refleja ya el
        // encolado (si la foto falla y la app muere, el
        // reintento sabe que la op YA está en la cola).
        await LocalDb.instance.guardarIntentoInscripcion(
          opUuid: opUuid,
          payloadJson: payloadIntentoJson,
          encolada: true,
        );
      }
      if (fotoPath != null) {
        // v1.2.9: usar la cola persistente (no fotos_pendientes).
        await _encolarFotoSegura(
          opUuid: opUuid,
          rutaOriginal: fotoPath,
        );
      }
      // Guardado completo: el intento se cierra (también el
      // persistido).
      _opUuidIntento = null;
      _payloadIntentoJson = null;
      _opIntentoEncolada = false;
      await LocalDb.instance.borrarIntentoInscripcion();
      if (!mounted) return;
      // 1.35 (UI-02): la inscripción guardada se siente.
      Tacto.confirmacion();
      mostrarSnack(context, 'Guardado (se sincronizará)', significado: SignificadoChip.exito);
      Navigator.of(context).pop();
      SyncEngine.instance.push();
    } catch (e) {
      if (!mounted) return;
      AppLog.error('inscribir', 'guardar_fallo', d: '$e');
      mostrarSnack(context, 'Error: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
    } finally {
      if (mounted) {
        setState(() {
          _guardando = false;
          _confirmandoGuardado = false;
        });
      }
    }
  }

  Future<Map<String, double>> _precios() async {
    final aj = await LocalDb.instance.getAjustes();
    // Yunque B (YB-DIN-02): lector tolerante (ver
    // dialogo_pago): un importe como texto no puede tumbar
    // el alta con un TypeError.
    // P-GES-02 (1.48): SIN literales de reserva (2000/600/
    // 1200/2500) — si una clave de ajustes falta o no es un
    // importe válido, se lanza PrecioNoDisponible y el alta
    // se bloquea diciéndolo; nunca se inscribe cobrando un
    // precio inventado. (Las etiquetas de referencia del
    // FutureBuilder son solo pintura mientras carga y van
    // anunciadas como referencia; el cobro real pasa por
    // aquí.)
    double exigir(String claveAj, String clave) {
      final v = montoAjusteTolerante(aj[claveAj]);
      if (v == null || v <= 0) throw PrecioNoDisponible(clave);
      return v;
    }

    return {
      'mensual': exigir('mensualidad', 'mensual'),
      'semanal': exigir('pago_semanal', 'semanal'),
      'quincenal': exigir('pago_quincenal', 'quincenal'),
      // v1.3.9 (Bug 2): tarifa por transferencia (difiere del efectivo).
      'transfer': exigir('transferencia', 'transfer'),
    };
  }

  /// 1.49 (A6d-01): los controladores que alimentan la
  /// pintura en vivo (barra de pasos, resumen y aviso de
  /// invitado), fusionados para los ListenableBuilder de
  /// build — sustituye al antiguo _refrescar global de T61.
  Listenable get _escuchaEnVivo =>
      Listenable.merge([_nombre, _telefono, _dias, _monto]);

  /// SL-3 (G02-1): ¿la membresía pasaría el guardado? La
  /// MISMA regla de _guardarAhora: en Casa no hay cobro
  /// (completa sin pago); con período personalizado hacen
  /// falta días y monto válidos (el guardado rechaza
  /// «Indica días y monto válidos»); con cualquier otro
  /// período, la selección siempre trae un período válido.
  /// Antes la barra copiaba el estado de «Datos» y daba la
  /// membresía por completa con datos que el guardado
  /// rechazaba.
  bool get _membresiaOkSegunGuardado {
    if (_cuentaCasa) return true;
    // 1.39 (G2-02): un tipo personalizado sin selección (o con
    // monto/días en cero) tampoco pasa el guardado — la barra
    // copia la MISMA regla, como manda SL-3.
    if (_periodo.startsWith('tipo:')) {
      final t = _tipoCustomSel;
      return tipoCustomListoParaGuardar(
        haySeleccion: t != null,
        dias: t?.dias ?? 0,
        monto: t?.monto ?? 0,
      );
    }
    if (_periodo != 'personalizado') return true;
    // 1.39 (G2-04): mismo parseo de la casa que _montoPeriodo.
    final v = parseMontoEditable(_monto.text);
    return _diasPeriodo() > 0 && v != null && v > 0;
  }

  /// DES-FL-03 (aprobada por Jc el 2026-11-21): la barra
  /// de pasos con etiquetas «Datos — Membresía — Foto»
  /// (1.25 T61) desaparece: el formulario es una sola
  /// página con scroll, no un asistente por pasos, y los
  /// títulos de las tarjetas de abajo ya rotulan cada
  /// bloque. Queda solo su línea fina de progreso (3 dp,
  /// sin etiquetas) bajo la banda de sync, con el MISMO
  /// cálculo de completitud de siempre (SL-3: cada paso
  /// deriva su estado de las validaciones del guardado;
  /// Foto es opcional y cuenta como completa). El salto a
  /// la sección con error lo sigue haciendo el guardado al
  /// fijar el foco.
  Widget _lineaProgreso() {
    final tel = _telefono.text.trim();
    // 1.29 (FB-07): «Datos» valida lo mismo que el
    // guardado: vacío o sanitizable a 8 dígitos.
    final telSano = tel.isEmpty ? '' : (sanitizarTelefono(tel) ?? '');
    // 1.38 Yunque C-H3: «Datos» NO exige validarCarnet —
    // el guardado acepta cualquier carnet (rectificación
    // de Jc 2026-11-20: el formato nunca rechaza, solo
    // avisa «conviene revisarlo»); exigir 6/11 aquí dejaba
    // la barra en 2/3 con un carnet no estándar válido
    // para guardar. El carnet, vacío o con contenido, no
    // bloquea la completitud de «Datos».
    final datosOk = _nombre.text.trim().isNotEmpty &&
        (tel.isEmpty || sanitizarTelefono(tel) != null) &&
        (!_crearAccesoApp || validarTelefono(telSano));
    final completos = (datosOk ? 1 : 0) +
        (_membresiaOkSegunGuardado ? 1 : 0) +
        1; // Foto: opcional, cuenta como completa.
    return Material(
      color: AppColores.superficie(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppEspacio.md,
            AppEspacio.xs, AppEspacio.md, AppEspacio.xs),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          child: LinearProgressIndicator(
            value: completos / 3,
            minHeight: 3,
            backgroundColor: AppColores.borde(context),
            color: AppColores.naranja,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBarIron(
        widget.conversion != null ? 'Convertir invitado en cliente' : 'Inscribir cliente',
      ),
      body: Column(
        children: [
          const SyncBanner(compact: true),
          // 1.49 (A6d-01): solo la línea se repinta al teclear.
          ListenableBuilder(
            listenable: _escuchaEnVivo,
            builder: (context, _) => _lineaProgreso(),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: [
                // v1.5.0 (Bloque G): aviso de conversión en curso.
                if (widget.conversion != null) ...[
                  Tarjeta(
                    color:
                        AppColores.info.withValues(alpha: 0.10),
                    child: Row(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.swap_horiz_rounded,
                            color: AppColores.info),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          // 1.25 T117 (F1-68): el aviso va en
                          // viñetas cortas, no en un párrafo único.
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Estás convirtiendo a un invitado '
                                'registrado desde la app de clientes.',
                                style: AppTexto.secundario,
                              ),
                              const Text(
                                '• Al guardar, pasa a ser cliente '
                                'con los datos de este formulario.',
                                style: AppTexto.secundario,
                              ),
                              if (widget
                                  .conversion!.medidas.isNotEmpty)
                                Text(
                                  '• Trae ${widget.conversion!.medidas.length} '
                                  '${widget.conversion!.medidas.length == 1 ? 'medida autodeclarada' : 'medidas autodeclaradas'}: el '
                                  'servidor verifica cuáles son de '
                                  'este invitado y solo importa las '
                                  'confirmadas.',
                                  style: AppTexto.secundario,
                                ),
                              const Text(
                                '• El resultado de la verificación '
                                'se ve al confirmarse la conversión.',
                                style: AppTexto.secundario,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.md),
                ],
                // Bloque 1: información personal
                Tarjeta(
                  key: _claveDatos,
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.person_rounded,
                              color: AppColores.textoSecundario(context)),
                          SizedBox(
                              width: AppEspacio.sm),
                          Text('Información personal',
                              style: AppTexto.titulo),
                        ],
                      ),
                      const SizedBox(
                          height: AppEspacio.md),
                      CampoTexto(
                          controller: _nombre,
                          focusNode: _focoNombre,
                          errorText: _errNombre,
                          onChanged: (v) {
                            if (_errNombre != null &&
                                v.trim().isNotEmpty) {
                              setState(() => _errNombre = null);
                            }
                          },
                          etiqueta:
                              'Nombre completo *'),
                      const SizedBox(
                          height: AppEspacio.md),
                      const Text('Sexo:',
                          style: AppTexto.cuerpo),
                      const SizedBox(
                          height: AppEspacio.sm),
                      Row(
                        children: [
                          ChoiceChip(
                              label:
                                  const Text('Masculino'),
                              avatar: const Icon(
                                  Icons.male_rounded,
                                  size: 18),
                              selected: _sexo == 'M',
                              onSelected: (_) =>
                                  setState(
                                      () => _sexo = 'M')),
                          const SizedBox(
                              width: AppEspacio.sm),
                          ChoiceChip(
                              label:
                                  const Text('Femenino'),
                              avatar: const Icon(
                                  Icons.female_rounded,
                                  size: 18),
                              selected: _sexo == 'F',
                              onSelected: (_) =>
                                  setState(
                                      () => _sexo = 'F')),
                        ],
                      ),
                      const SizedBox(
                          height: AppEspacio.md),
                      CampoTelefono(
                          controller: _telefono,
                          focusNode: _focoTelefono,
                          errorText: _errTelefono,
                          onChanged: (v) {
                            final t = v.trim();
                            // 1.29 (FB-07) + 1.30 (D3, UI130-14):
                            // CampoTelefono limpia los dígitos al
                            // teclear (el internacional pegado colapsa
                            // a los 8 locales y el +53 es solo el
                            // prefijo visual); el aviso en vivo sigue
                            // aceptando lo que el guardado sanitiza.
                            setState(() => _errTelefono =
                                (t.isEmpty || sanitizarTelefono(t) != null)
                                    ? null
                                    : 'Teléfono inválido: 8 dígitos empezando con 5 o 6');
                          },
                          etiqueta: 'Teléfono (8 dígitos)',
                          icono: Icons.phone_rounded),
                      // 1.32 (Disparador 2B · Compuerta 2):
                      // si el número tecleado pertenece a un
                      // invitado de la caché LOCAL, se avisa de
                      // que al guardar su cuenta sube sola a
                      // cliente (1.40: conversión automática) y
                      // se ofrece su ficha. Sin caché o sin
                      // coincidencia, no ocupa espacio.
                      if (widget.conversion == null)
                        // 1.49 (A6d-01): el aviso depende del
                        // teléfono tecleado — se repinta solo él
                        // al teclear, no todo el formulario.
                        ListenableBuilder(
                            listenable: _telefono,
                            builder: (context, _) {
                          final coincide =
                              InvitadosService.invitadoPorTelefonoEnCache(
                                  _cacheInvitados2B, _telefono.text);
                          if (coincide == null) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(
                                top: AppEspacio.md),
                            child: Tarjeta(
                              color: AppColores.alerta
                                  .withValues(alpha: 0.12),
                              child: Row(
                                children: [
                                  const Icon(
                                      Icons.person_search_rounded,
                                      color: AppColores.alerta),
                                  const SizedBox(
                                      width: AppEspacio.sm),
                                  Expanded(
                                    child: Text(
                                      'Este número pertenece al '
                                      'invitado ${coincide.nombre}. '
                                      'Si es la misma persona, al '
                                      'guardar su cuenta subirá sola '
                                      'a cliente, con su misma '
                                      'clave, sus rutinas y sus '
                                      'medidas. Si NO es la misma '
                                      'persona, no uses este número '
                                      'para inscribirla.',
                                      style: AppTexto.secundario,
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => Navigator.of(
                                            context)
                                        .push(RutaIron(
                                            builder: (_) =>
                                                InvitadoDetalleScreen(
                                                    invitadoId:
                                                        coincide.id))),
                                    child: const Text('Su ficha'),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      const SizedBox(
                          height: AppEspacio.md),
                      CampoTexto(
                          controller: _carnet,
                          focusNode: _focoCarnet,
                          errorText: _errCarnet,
                          onChanged: (v) {
                            // 1.37.1: el formato del carnet
                            // ya no produce error de campo
                            // (nunca bloquea); el aviso de
                            // fecha dudosa vive en
                            // _actualizarEsMenor, sin bloquear.
                            if (_errCarnet != null) {
                              setState(() => _errCarnet = null);
                            }
                          },
                          etiqueta:
                              'Carnet',
                          icono: Icons.badge_rounded,
                          teclado:
                              TextInputType.number),
                      // v1.5.0 (Bloque G): aviso de fecha
                      // imposible; NO bloquea el guardado.
                      if (_carnetFechaInvalida)
                        const AvisoFechaCarnet(),
                      // Q5 (cola 1.20): aviso de carnet que
                      // parece teléfono; tampoco bloquea.
                      if (_carnetPareceTelefono)
                        const AvisoCarnetTelefono(),
                      // 1.25 T117 (F1-65): en cuanto el carnet dice
                      // que es menor, su tarifa se anuncia aquí,
                      // junto al dato que la decide (antes solo se
                      // veía dentro del desplegable de meses).
                      if (_esMenor) ...[
                        const SizedBox(height: AppEspacio.sm),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ChipEstado.semantico(
                            // G-A-16 (1.39): sin la tarifa
                            // cargada, el chip lo dice (como el
                            // selector de meses) en vez de
                            // anunciar el valor inicial 1500
                            // como si fuera el vigente.
                            texto: _precioMenorCargado
                                ? 'Menor de edad · tarifa '
                                    '${fmtMonto(_precioMenorVal)} CUP/mes'
                                // 20×20 T3 · S04-10: fallo
                                // nombrado en el propio flujo
                                // (antes «cargando…» eterno).
                                : _precioMenorFallo
                                ? 'Menor de edad · tarifa no '
                                    'disponible: se reintentará '
                                    'al guardar'
                                : 'Menor de edad · tarifa cargando…',
                            significado: _precioMenorFallo
                                ? SignificadoChip.alerta
                                : SignificadoChip.info,
                            icono: Icons.child_care_rounded,
                          ),
                        ),
                      ],
                      // 1.25 T117 (F1-66): notas opcionales de la
                      // inscripción; viajan en la op y quedan en la
                      // ficha del cliente.
                      const SizedBox(height: AppEspacio.md),
                      CampoTexto(
                          controller: _notas,
                          etiqueta: 'Notas (opcional)',
                          icono: Icons.note_alt_rounded,
                          maxLineas: 2),
                    ],
                  ),
                ),
                const SizedBox(
                    height: AppEspacio.md),
                // 1.25 T19: las decisiones junto al dato del que
                // dependen (antes vivían al final del formulario):
                // el acceso, junto al teléfono que lo exige; la
                // Casa, justo antes de la membresía que descarta.
                // v1.4.0 Paso 2 (propuesta 11): acceso a la app de
                // clientes al inscribir (solo dueño; el PIN llega por
                // Telegram a Jc cuando el cliente sincroniza).
                if (AuthService().isOwner) ...[
                  // 1.38 (DES-FL-02): la decisión va DELIMITADA
                  // en su tarjeta, como los bloques vecinos
                  // (Regla 5) — no suelta entre tarjetas.
                  Tarjeta(
                    child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                        'Crear acceso a la app de clientes'),
                    subtitle: const Text(
                        'Requiere el teléfono de arriba, de 8 '
                        'dígitos. El PIN se genera al sincronizar '
                        'y le llega a Jc por Telegram para '
                        'entregarlo al cliente.',
                        style: AppTexto.secundario),
                    value: _crearAccesoApp,
                    onChanged: (v) {
                      setState(() => _crearAccesoApp = v);
                      // 136-696: al ACTIVAR «Crear acceso»,
                      // el teléfono se valida en el acto (no
                      // recién al guardar).
                      if (v) {
                        final tel = _telefono.text.trim();
                        final sano = tel.isEmpty
                            ? ''
                            : (sanitizarTelefono(tel) ?? '');
                        if (!validarTelefono(sano)) {
                          _fijarError('telefono',
                              'Para crear el acceso de la app '
                              'hace falta un teléfono válido de '
                              '8 dígitos.');
                        }
                      }
                    },
                    ),
                  ),
                  const SizedBox(height: AppEspacio.md),
                ],
                // v1.7.0: inscribir como Cuenta a la Casa (solo
                // dueño; no aplica en una conversión de invitado,
                // que sigue su flujo con pago).
                if (AuthService().isOwner &&
                    widget.conversion == null) ...[
                  // 1.38 (DES-FL-02): delimitada en su tarjeta,
                  // como el bloque de acceso y los vecinos.
                  Tarjeta(
                    child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Cuenta a la Casa'),
                    subtitle: const Text(
                        'Sin cobro y sin vencimiento: acceso '
                        'permanente. No cuenta en nómina ni en '
                        'avisos. Solo el dueño puede otorgarla.',
                        style: AppTexto.secundario),
                    value: _cuentaCasa,
                    onChanged: _confirmandoCasa
                        ? null
                        : (v) async {
                      if (!v) {
                        setState(() => _cuentaCasa = false);
                        return;
                      }
                      setState(() => _confirmandoCasa = true);
                      // T19: activar la Casa aparta la
                      // membresía elegida abajo; se dice antes
                      // de que ocurra, no después.
                      // 1.36 H-C2 (136-698): el texto dice lo
                      // que el comportamiento hace — la
                      // selección NO se borra: si la Casa se
                      // quita, la membresía vuelve tal cual
                      // estaba (antes el diálogo decía
                      // «se descarta» y no era verdad).
                      final ok = await DialogoApp.confirmar(
                        context,
                        titulo: '¿Inscribir como Cuenta a la Casa?',
                        mensaje:
                            'La Casa no cobra: mientras esté '
                            'activa, la mensualidad elegida no se '
                            'usa ni se cobra, y el cliente queda '
                            'con acceso permanente, sin '
                            'vencimiento. Si quitas la Casa, la '
                            'selección de mensualidad vuelve tal '
                            'cual estaba.',
                        aceptar: 'Sí, es Casa',
                        icono: Icons.home_rounded,
                      );
                      if (ok == true && mounted) {
                        setState(() => _cuentaCasa = true);
                      }
                      if (mounted) {
                        setState(() => _confirmandoCasa = false);
                      }
                    },
                    ),
                  ),
                  const SizedBox(height: AppEspacio.md),
                ],
                // Bloque 2: membresía (con Cuenta a la Casa no hay
                // cobro: se sustituye por el aviso dorado).
                if (!_cuentaCasa)
                Tarjeta(
                  key: _claveMembresia,
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                              Icons.card_membership_rounded,
                              color: AppColores.textoSecundario(context)),
                          SizedBox(
                              width: AppEspacio.sm),
                          Text('Mensualidad',
                              style: AppTexto.titulo),
                        ],
                      ),
                      const SizedBox(
                          height: AppEspacio.md),
                      // 20×20 T5 · S04-32: el método va ANTES del período
                      // (la tarifa mensual depende de él: elegir
                      // período con la tarifa del otro método
                      // inducía a error). v1.3.9 (Bug 2):
                      // selector de método de pago del período
                      // inicial. Patrón visual de dialogo_pago.dart.
                      const SizedBox(height: AppEspacio.md),
                      const Text('Método de pago:',
                          style: AppTexto.cuerpo),
                      const SizedBox(height: AppEspacio.sm),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ChoiceChip(
                              label: const Text('Efectivo'),
                              avatar: const Icon(Icons.payments_rounded, size: 18),
                              selected: _metodoPago == 'efectivo',
                              onSelected: (_) => setState(
                                  () => _metodoPago = 'efectivo')),
                          const SizedBox(width: 8),
                          ChoiceChip(
                              label: const Text('Transferencia'),
                              avatar: const Icon(Icons.smartphone_rounded, size: 18),
                              selected: _metodoPago == 'transferencia',
                              onSelected: (_) => setState(
                                  () => _metodoPago = 'transferencia')),
                        ],
                      ),
                      const Text('Período inicial:',
                          style: AppTexto.cuerpo),
                      const SizedBox(
                          height: AppEspacio.sm),
                      FutureBuilder<
                          Map<String, double>>(
                        future: _preciosFut,
                        builder: (ctx, snap) {
                          // 20×20 T5 · S04-01/S04-25: sin
                          // mapa vigente NO hay cifra en las
                          // etiquetas: «cargando…» o «no
                          // disponible», nunca un precio de
                          // referencia presentado como real.
                          final pr = snap.data;
                          String etiquetaPrecio(String clave) =>
                              pr == null
                                  ? (snap.hasError
                                      ? 'precio no disponible'
                                      : 'cargando precio…')
                                  : '${fmtMonto(pr[clave])} CUP';
                          // 1.36 H-B2 (136-694): si los
                          // precios no cargaron, se DICE.
                          if (snap.hasError) {
                            AppLog.error('inscribir',
                                'precios_fallo',
                                d: '${snap.error}');
                          }
                          return Column(
                            crossAxisAlignment:
                                CrossAxisAlignment
                                    .start,
                            children: [
                              if (snap.hasError)
                                Padding(
                                  padding: const EdgeInsets.only(
                                      bottom: AppEspacio.sm),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'No se pudieron cargar '
                                          'los precios actuales: '
                                          'sin precio vigente no se '
                                          'puede inscribir.',
                                          style: AppTexto.metadato
                                              .copyWith(
                                                  color: AppColores
                                                      .errorTexto(
                                                          context)),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => setState(
                                            () => _preciosFut =
                                                _precios()),
                                        child:
                                            const Text('Reintentar'),
                                      ),
                                    ],
                                  ),
                                ),
                              if (_errorTipos)
                                Padding(
                                  padding: const EdgeInsets.only(
                                      bottom: AppEspacio.sm),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'No se pudieron cargar '
                                          'los tipos de pago '
                                          'personalizados.',
                                          style: AppTexto.metadato
                                              .copyWith(
                                                  color: AppColores
                                                      .errorTexto(
                                                          context)),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed:
                                            _cargarTiposCustom,
                                        child:
                                            const Text('Reintentar'),
                                      ),
                                    ],
                                  ),
                                ),
                              SelectorIronForm<String>(
                                valorInicial: _periodo ==
                                        'mensual'
                                    ? 'mensual:$_meses'
                                    : _periodo,
                                tituloPanel: 'Período',
                                opciones: [
                                  OpcionSelector(
                                      'semanal',
                                      'Semana (${etiquetaPrecio('semanal')})'),
                                  OpcionSelector(
                                      'quincenal',
                                      'Quincena (${etiquetaPrecio('quincenal')})'),
                                  for (final m
                                      in [1, 2, 3])
                                    OpcionSelector(
                                        'mensual:$m',
                                        _esMenor &&
                                                !_precioMenorCargado
                                            // 20×20 T3 · S04-10:
                                            // el selector también
                                            // distingue fallo de
                                            // carga en curso.
                                            ? _precioMenorFallo
                                                ? '$m mes${m == 1 ? '' : 'es'} (tarifa de menor no disponible)'
                                                : '$m mes${m == 1 ? '' : 'es'} (cargando tarifa de menor…)'
                                            : _esMenor
                                            ? '$m mes${m == 1 ? '' : 'es'} (${fmtMonto(_precioMenorVal * m)} CUP) — Menor de edad'
                                            // v1.3.9 (Bug 2): mostrar tarifa según método de pago elegido.
                                            : pr == null
                                                ? '$m mes${m == 1 ? '' : 'es'} (${etiquetaPrecio(_metodoPago == 'transferencia' ? 'transfer' : 'mensual')})'
                                                : '$m mes${m == 1 ? '' : 'es'} (${fmtMonto((_metodoPago == 'transferencia' ? pr['transfer']! : pr['mensual']!) * m)} CUP)'),
                                  // v1.3.9: tipos personalizados (ej. "Oferta 50%")
                                  for (final t
                                      in _tiposCustom)
                                    OpcionSelector(
                                        'tipo:${t.id}',
                                        // 1.25 T117 (F1-62): los días
                                        // del tipo van en la etiqueta:
                                        // dos ofertas con igual monto
                                        // y distinta duración ya no se
                                        // confunden.
                                        '${t.nombre} · ${t.dias} días · ${fmtMonto(t.monto)} CUP'),
                                  const OpcionSelector(
                                      'personalizado',
                                      'Personalizado…'),
                                ],
                                alCambiar: (v) =>
                                    setState(() {
                                  // 20×20 T3 · S04-10: cambiar
                                  // el período limpia su error
                                  // persistente.
                                  _errPeriodo = null;
                                  if (v ==
                                          'semanal' ||
                                      v ==
                                          'quincenal' ||
                                      v ==
                                          'personalizado') {
                                    _periodo = v!;
                                    _tipoCustomSel = null;
                                    // Argón #7A-1: sin meses residuales.
                                    _meses = 1;
                                  } else if (v!
                                      .startsWith(
                                          'tipo:')) {
                                    // v1.3.9: tipo personalizado
                                    _periodo = v;
                                    // Argón #7A-1: sin meses residuales.
                                    _meses = 1;
                                    final id = v
                                        .substring(5);
                                    // Pasada 2 de Argón (#4.2,
                                    // 1.20): búsqueda sin
                                    // firstWhere/orElse-first —
                                    // si la lista se recargó
                                    // vacía entre el build y el
                                    // toque, .first lanzaba
                                    // StateError. Sin hallazgo,
                                    // la selección queda null.
                                    _tipoCustomSel = null;
                                    for (final t
                                        in _tiposCustom) {
                                      if (t.id == id) {
                                        _tipoCustomSel = t;
                                        break;
                                      }
                                    }
                                  } else {
                                    _periodo =
                                        'mensual';
                                    _tipoCustomSel =
                                        null;
                                    _meses = int.parse(
                                        v.split(
                                            ':')[1]);
                                  }
                                }),
                              ),
                              // 20×20 T3 · S04-10: el error
                              // persistente del período, junto
                              // al selector que lo decide.
                              if (_errPeriodo != null) ...[
                                const SizedBox(
                                    height: AppEspacio.sm),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(_errPeriodo!,
                                      style: AppTexto.metadato
                                          .copyWith(
                                              color: AppColores
                                                  .errorTexto(
                                                      context))),
                                ),
                              ],
                              // 1.36 H-B2 (136-695): los
                              // campos de «Personalizado»
                              // entran con AnimatedSize.
                              AnimatedSize(
                                duration: AppMovimiento.corta,
                                alignment: Alignment.topCenter,
                                child: _periodo == 'personalizado'
                                    ? Padding(
                                        padding: const EdgeInsets
                                            .only(
                                            top: AppEspacio.md),
                                        child: Row(
                                  children: [
                                    Expanded(
                                      child:
                                          CampoTexto(
                                              controller:
                                                  _dias,
                                              etiqueta:
                                                  'Días',
                                              teclado:
                                                  TextInputType
                                                      .number),
                                    ),
                                    const SizedBox(
                                        width: AppEspacio
                                            .sm),
                                    Expanded(
                                      child:
                                          CampoTexto(
                                              controller:
                                                  _monto,
                                              etiqueta:
                                                  'Monto (CUP)',
                                              teclado: const TextInputType
                                                  .numberWithOptions(
                                                  decimal:
                                                      true)),
                                        ),
                                  ],
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          );
                        },
                      ),
                      // 1.35 (CAMPO-8): selector «Comenzó el».
                      // Por defecto HOY (el pago se asienta
                      // hoy); elegir otra fecha es la
                      // excepción: el pago se asienta en ESA
                      // fecha y la cobertura corre desde ella.
                      const SizedBox(height: AppEspacio.md),
                      const Text('Comenzó el:',
                          style: AppTexto.cuerpo),
                      const SizedBox(height: AppEspacio.sm),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(
                                  Icons.calendar_month_rounded,
                                  size: 18),
                              label: Text(_inicioEsExcepcion
                                  ? fmtFecha(_inicioIso)
                                  : 'Hoy (${fmtFecha(hoyHabanaIso())})'),
                              onPressed: _elegirFechaInicio,
                            ),
                          ),
                          if (_inicioEsExcepcion)
                            TextButton(
                              onPressed: () => setState(
                                  () => _fechaInicioSel = null),
                              child: const Text('Volver a hoy'),
                            ),
                        ],
                      ),
                      if (_inicioEsExcepcion) ...[
                        const SizedBox(height: AppEspacio.sm),
                        Text(
                          'El pago se asentará el '
                          '${fmtFecha(_inicioIso)} (en la caja y '
                          'la nómina de ese día) y la cobertura '
                          'corre desde ese día.',
                          style: AppTexto.secundario,
                        ),
                      ],
                    ],
                  ),
                ),
                if (_cuentaCasa) ...[
                  Tarjeta(
                    color: AppColores.casaFondo,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.home_rounded,
                            color: AppColores.casaIcono),
                        const SizedBox(width: AppEspacio.sm),
                        Expanded(
                          child: Text(
                            'Cuenta a la Casa: sin cobro y sin '
                            'vencimiento. Esta persona usa el gym '
                            'como cliente activo siempre; no entra '
                            'en nómina ni en avisos de vencimiento.',
                            style: AppTexto.secundario.copyWith(
                                color: AppColores.casaTexto),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppEspacio.md),
                ],
                const SizedBox(
                    height: AppEspacio.md),
                // Bloque 3: fotografía
                Tarjeta(
                  key: _claveFoto,
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          // 1.29 (D-15): icono canónico de foto
                          // de la tabla D-07 (photo_camera_rounded).
                          Icon(Icons.photo_camera_rounded,
                              color: AppColores.textoSecundario(context)),
                          SizedBox(
                              width: AppEspacio.sm),
                          Text('Fotografía',
                              style: AppTexto.titulo),
                        ],
                      ),
                      const SizedBox(
                          height: AppEspacio.md),
                      if (_foto != null)
                        // 1.48 (F2A-10): la foto de inscripción
                        // se puede ver COMPLETA al tocarla, no
                        // solo el recorte cover de 200 dp
                        // (024-04).
                        GestureDetector(
                          onTap: () => showDialog<void>(
                            context: context,
                            builder: (ctx) => Dialog(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Image.file(_foto!,
                                        fit: BoxFit.contain,
                                        // 1.49 (A6d-02): el visor no
                                        // pinta más ancho que la
                                        // pantalla física.
                                        cacheWidth:
                                            (MediaQuery.sizeOf(ctx)
                                                    .width *
                                                MediaQuery
                                                    .devicePixelRatioOf(
                                                        ctx))
                                                .round()),
                                  ),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx),
                                      child: const Text('Cerrar'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius:
                                BorderRadius.circular(
                                    AppRadio.md),
                            child: Image.file(_foto!,
                                height: 200,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                // 1.49 (A6d-02): miniatura de 200 dp
                                // acotada al ancho físico de
                                // pantalla, no al original entero.
                                cacheWidth: (MediaQuery.sizeOf(context)
                                        .width *
                                    MediaQuery.devicePixelRatioOf(
                                        context))
                                    .round()),
                          ),
                        ),
                      if (_foto != null)
                        const SizedBox(
                            height: AppEspacio.sm),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(
                                  Icons.photo_camera_rounded),
                              label: const Text(
                                  'Cámara'),
                              onPressed: () =>
                                  _tomarFoto(
                                      ImageSource
                                          .camera),
                            ),
                          ),
                          const SizedBox(
                              width: AppEspacio.sm),
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(
                                  Icons.photo_library_rounded),
                              label: const Text(
                                  'Galería'),
                              onPressed: () =>
                                  _tomarFoto(
                                      ImageSource
                                          .gallery),
                            ),
                          ),
                        ],
                      ),
                      // 1.25 T117 (F1-64): una foto equivocada se
                      // puede quitar sin salir de la pantalla.
                      if (_foto != null)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18),
                            label: const Text('Quitar foto'),
                            // 1.36 H-B2 (136-693): quitar la
                            // foto BORRA el archivo descartado
                            // en segundo plano (antes solo se
                            // soltaba la referencia y el
                            // original quedaba huérfano).
                            // 1.50 (A6d-26): durante el
                            // guardado el botón se deshabilita
                            // — quitar la foto a mitad de
                            // encolarFoto dejaba la op sin
                            // su archivo.
                            onPressed: _guardando
                                ? null
                                : () {
                              final descartada = _foto;
                              setState(() => _foto = null);
                              if (descartada != null) {
                                unawaited(() async {
                                  try {
                                    await descartada.delete();
                                  } catch (_) {}
                                }());
                              }
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppEspacio.lg),
              ],
            ),
          ),
          // V33: la acción de guardar vive en una barra fija
          // inferior, separada del contenido — siempre visible
          // sin bajar al final del formulario. Con el teclado
          // abierto la barra sube con él y el formulario sigue
          // desplazable en su Expanded (ningún campo queda
          // atrapado debajo).
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(AppEspacio.lg,
                  AppEspacio.sm, AppEspacio.lg, AppEspacio.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1.25 T60: resumen EN VIVO sobre el botón
                  // — monto, período, método y vencimiento
                  // se ven mientras se rellena, no solo en
                  // el diálogo final. Sale de los mismos
                  // cálculos del guardado (_montoPeriodo).
                  // 1.49 (A6d-01): solo el resumen se repinta
                  // al teclear (su FutureBuilder ya no se
                  // reinicia con cada pulsación del formulario).
                  ListenableBuilder(
                    listenable: _escuchaEnVivo,
                    builder: (context, _) => _resumenEnVivo(),
                  ),
                  const SizedBox(height: AppEspacio.sm),
                  // 1.36 H-B2 (136-697): el botón conserva
                  // su rótulo y enseña el progreso (antes lo
                  // sustituía un spinner sin texto).
                  BotonPrimario(
                    // 1.25 T117 (F1-67): en modo conversión el
                    // botón dice la acción real, no la genérica.
                    texto: widget.conversion != null
                        ? 'Convertir en cliente'
                        : 'Guardar inscripción',
                    icono: Icons.check_rounded,
                    cargando: _confirmandoGuardado,
                    onPressed: _guardando ? null : _guardar,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
