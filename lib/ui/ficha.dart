/// Ficha del cliente: foto, datos, edad del carnet, notas,
/// estado de pago, edición y registro de pagos.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';


import '../auth.dart';
import '../permisos_entrenador.dart';
import '../mediciones_cliente.dart';
import '../precio_cobro.dart';
import '../tarifa_especial.dart';
import '../tiempo.dart';
import '../congelaciones_gestion.dart';
import '../comprobantes.dart';
import '../conciliacion.dart';
import '../fotos.dart';
import '../fotos_cola.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../servicios.dart' as servicios_svc;
import '../sync.dart';
import '../cliente_protegido.dart';
import '../clientes_cli.dart' hide clientePorId; // INTEGRACIÓN 1.48: se usa el clientePorId async de negocio.dart
import 'app_bar.dart';
import 'componentes.dart';
import 'hoja_accion.dart';
import 'permisos_ui.dart';
import 'conciliacion.dart';
import 'dialogo_pago.dart';
import 'panel_bloque2.dart';
import 'preview_cobro.dart';
import 'tarifas_especiales.dart';
import 'tarjetas_wa.dart'
    show TarjetaWaRegaloCumple, mostrarCompartirTarjetaWa;
import 'diseno.dart';
import 'primitivas.dart';
import 'reservas.dart';
import 'ficha_acceso_app.dart';
import 'ficha_congelacion.dart';
import 'ficha_marcas.dart';
import 'servicios.dart';
import 'venta_suplemento.dart';
import 'ficha_que_falta.dart';
import 'ficha_secciones.dart';
import 'foto_personal_ficha.dart';
import 'fotos_progreso_nube_ficha.dart';
import 'foto_elegir.dart';
import 'medidas_cliente.dart';
import 'pestana_progreso.dart';
import 'reparar_sync_screen.dart';
import 'skeleton.dart';
import 'widgets.dart';
import '../errores_sync.dart';
import '../app_log.dart';

/// Payload de la renovación rápida (1 mes en efectivo).
/// Función pura (testeable sin montar la pantalla): el preview
/// necesita 'monto' y 'pagado_hasta' — sin ellos mostraría 0 CUP
/// y sin vencimiento. Igual que _pagar, el dueño no se debe a sí
/// mismo ('entregado': 1).
Map<String, dynamic> payloadRenovacionRapida({
  required int clienteId,
  required double mensualidad,
  required String nuevoVencimiento,
  required String fecha,
  required bool esDueno,
  // Ronda 3-9 #3: tipo de precio (p. ej. 'menores') para que el
  // servidor aplique el precio correcto y el preview lo rotule.
  String? tipoId,
}) =>
    {
      'cliente_id': clienteId,
      'periodo': 'mensual',
      'meses': 1,
      'metodo': 'efectivo',
      'fecha': fecha,
      'monto': mensualidad,
      'pagado_hasta': nuevoVencimiento,
      if (esDueno) 'entregado': 1,
      if (tipoId != null) 'tipo_id': tipoId,
    };

/// Decisión de visibilidad de foto en ficha (panel Terra, ajuste
/// foto 2026-10-29). Tabla completa:
/// - intención 'eliminar' (BD) → no mostrar.
/// - intención 'poner' o null con consulta OK → mostrar.
/// - consulta fallida sin tombstone → mostrar (fail-open del caso
///   real: BD bloqueada sin eliminaciones pendientes).
/// - consulta fallida con tombstone de sesión → no mostrar (no
///   resucitar una eliminación pendiente de sincronizar, F2).
/// La carrera de una eliminación DURANTE la descarga la cubre el
/// guard _fotoGen en _cargar, no este helper.
bool mostrarFotoFicha({
  required String? intencionBd,
  required bool consultaFallida,
  required bool eliminadaEnSesion,
}) {
  if (intencionBd == 'eliminar') return false;
  if (intencionBd == null && consultaFallida && eliminadaEnSesion) {
    return false;
  }
  return true;
}

/// CAMPO-G17: comparte la felicitación del regalo de
/// cumpleaños CON su tarjeta póster (TarjetaWaRegaloCumple)
/// por la hoja del sistema, con [mensaje] como texto de
/// acompañamiento. La comparten la ficha y la pantalla de
/// Cumpleaños (pieza hermana): cada puerta pasa SU mensaje
/// (la ficha, su _mensajeRegalo; Cumpleaños, el canónico
/// mensajeCumpleConRegalo) — la tarjeta es solo el canal de
/// envío de la felicitación y NUNCA vuelve a aplicar el
/// regalo, que cada flujo aplica una sola vez por su vía.
///
/// La foto es la ESTABLECIDA del cliente — la misma que la
/// ficha enseña: primero [fotoEnPantalla] si la puerta ya la
/// tiene en pantalla; si no, se resuelve por el camino de
/// _cargar de la ficha (foto_local → caché de fotos, SOLO
/// caché: compartir no se cuelga de la red) y SOLO si la
/// decisión de visibilidad la mostraría (mostrarFotoFicha:
/// una foto con eliminación pendiente NO se resucita ni en
/// la tarjeta). La precarga va con tope de 3 s (lección C16
/// de Clientes: capturar sin esperar la foto la deja vacía):
/// si la foto no decodifica a tiempo o falla, la tarjeta
/// sale con el logo, nunca con el hueco.
///
/// ARGON-RESTO-B (B10): devuelve si la imagen se compartió
/// de verdad por la hoja del sistema (el bool de
/// mostrarCompartirTarjetaWa): quien llama decide con eso
/// si pedir la confirmación de envío. La ficha lo espera
/// sin usar el dato; Cumpleaños lo usa.
Future<bool> compartirTarjetaRegaloCumple(
  BuildContext context, {
  required int clienteId,
  required Map<String, dynamic>? fila,
  File? fotoEnPantalla,
  required String nombre,
  required String hastaFmt,
  required String? anteriorFmt,
  required String mensaje,
}) async {
  File? foto = fotoEnPantalla;
  // 20×20 T4 · S03-01: la puerta de visibilidad manda
  // TAMBIÉN sobre fotoEnPantalla — antes, con la foto ya
  // en pantalla, el compartir ni consultaba la intención:
  // una foto con eliminación pendiente (o ya eliminada
  // tras cargarla) se resucitaba en la tarjeta compartida.
  // La puerta es la misma de la ficha (guarda única).
  if (foto != null || fila != null) {
    var consultaFallida = false;
    String? intencionBd;
    try {
      intencionBd =
          await LocalDb.instance.ultimaIntencionFoto(clienteId);
    } catch (_) {
      consultaFallida = true;
    }
    if (!mostrarFotoFicha(
      intencionBd: intencionBd,
      consultaFallida: consultaFallida,
      eliminadaEnSesion: LocalDb.fotoEliminadaEnSesion(clienteId),
    )) {
      foto = null;
    } else if (foto == null && fila != null) {
      final local = fila['foto_local'] as String?;
      if (local != null && local.isNotEmpty) {
        final f = File(local);
        if (await f.exists()) foto = f;
      }
      // Solo la CACHÉ (sin descargar): si la foto no está en
      // el teléfono, la tarjeta sale con el logo.
      foto ??=
          await FotoCache.instance.enCache(fila['foto_storage'] as String?);
    }
  }
  if (foto != null && context.mounted) {
    // ARGON-RESTO-B (B8): el fallo de DECODIFICACIÓN se
    // lee del callback onError, como fijó el patrón de
    // la casa en C16 — precacheImage NO siempre completa
    // su Future con error ante un archivo corrupto: el
    // fallo se reporta como FlutterError y el try/catch
    // solo no basta para cumplir el contrato «foto que
    // no decodifica = tarjeta con el logo».
    var precargaFallo = false;
    try {
      await precacheImage(
        // 1.49 (A6a-07): precarga acotada — la foto de la
        // tarjeta se pinta a 200 dp de alto; decodificar el
        // original entero solo para comprobar que decodifica
        // quemaba la RAM del momento más caliente de la ficha.
        providerFotoAcotada(FileImage(foto), ancho: 1080),
        context,
        onError: (_, __) => precargaFallo = true,
      ).timeout(const Duration(seconds: 3));
    } catch (_) {
      precargaFallo = true;
    }
    if (precargaFallo) foto = null;
  }
  if (!context.mounted) return false;
  return mostrarCompartirTarjetaWa(
    context,
    tarjeta: TarjetaWaRegaloCumple(
      nombre: nombre,
      hastaFmt: hastaFmt,
      anteriorFmt: anteriorFmt,
      foto: foto,
    ),
    texto: mensaje,
    nombreArchivo: 'regalo_cumpleanos',
  );
}

/// SL-2 G03-4: traductor del sexo del espejo para la ficha.
/// El diálogo de edición ya decía «Masculino»/«Femenino»
/// (ChoiceChip sobre 'M'/'F'); la fila pintaba la clave
/// cruda. Mismo vocabulario que el diálogo; una clave
/// desconocida no se pinta cruda.
String etiquetaSexoFicha(Object? sexo) => switch ('$sexo') {
      'M' => 'Masculino',
      'F' => 'Femenino',
      _ => '—',
    };

/// SL-2 G03-6: traductor del método de pago del espejo para
/// el histórico de la ficha. Una clave desconocida (la que
/// el servidor añada mañana) NO se pinta cruda: «Otro».
String etiquetaMetodoPagoFicha(Object? metodo) =>
    switch ('$metodo') {
      'efectivo' => 'Efectivo',
      'transferencia' => 'Transferencia',
      'cortesia' => 'Cortesía',
      _ => 'Otro',
    };

/// 1.28 (ítem fijo «ficha perezosa»): caché de secciones de
/// la ficha por (clave, versión). La lista de la ficha es un
/// ListView.builder y cada sección se crea SOLO si su versión
/// cambió; si no, se devuelve la INSTANCIA IDÉNTICA y el
/// framework ni la visita. Así, un enriquecimiento que solo
/// afecta a una sección (la foto que llega, el filtro del
/// historial) no reconstruye las demás — antes la ficha era
/// un ListView(children:) envuelto en FadeEntrada y CADA
/// setState asíncrono recomponía la lista entera: el scroll
/// avanzaba a tirones y regresaba (diagnóstico en
/// investigacion_lag_scroll.md).
/// 1.30 (Oleada 10, FICHA-04): la acción del momento de la
/// barra compacta de la ficha — UNA sola, por prioridad:
/// conciliar (solo el dueño, con una transferencia por
/// conciliar: es dinero cobrado y sin verificar — el caso
/// Emisley) > renovar (vencido: la mensualidad es el cobro
/// que toca) > acceso (sin acceso a la app y quien mira
/// puede darlo) > cobrar (el gesto de siempre). La Cuenta
/// a la Casa no cobra mensualidad: ninguna. Pura.
/// 1.37 (CAMPO-G5): la barra fija ya no la usa para elegir
/// entre renovar y cobrar — el primario es «Cobrar» siempre
/// y «Renovar» va de secundario —; la función sigue
/// decidiendo la prioridad de «Conciliar» en la barra y la
/// acción de cualquier otra superficie que la consulte.
String accionDelMomentoFicha({
  required bool esCasa,
  required bool vencido,
  required bool hayTransferenciaPorConciliar,
  required bool esDueno,
  required bool sinAcceso,
}) {
  if (esCasa) return 'ninguna';
  if (esDueno && hayTransferenciaPorConciliar) return 'conciliar';
  if (vencido) return 'renovar';
  if (sinAcceso) return 'acceso';
  return 'cobrar';
}

/// E3-F (F-A · «El cliente primero», REDISENO_FICHA_TARJETAS
/// §1.4): el estado de la membresía EN LLANO para la fila
/// que abre el bloque de información de la ficha — la
/// misma verdad que la insignia de la cabecera, dicha en
/// palabras en el cuerpo de la tarjeta que abre la
/// pestaña. Pura.
String textoEstadoLlanoFicha({
  required bool esCasa,
  required bool pausado,
  required int? dias,
}) {
  if (esCasa) return 'Cuenta a la Casa';
  if (pausado) return 'En congelación';
  if (dias == null) return 'Sin pagos';
  if (dias == 0) return 'Al día · vence hoy';
  if (dias > 0) {
    return dias == 1 ? 'Al día · queda 1 día' : 'Al día · quedan $dias días';
  }
  return dias == -1
      ? 'Vencido hace 1 día'
      : 'Vencido hace ${-dias} días';
}

class CacheSeccionesFicha {
  final Map<String, ({Object version, Widget widget})> _cache = {};

  /// Devuelve la instancia cacheada si la versión coincide
  /// (el framework ni visita esa sección); si no, adopta y
  /// devuelve [candidato].
  // 1.49 (A6a-04): el candidato llega como CONSTRUCTOR
  // perezoso: antes se evaluaba al llamar (Dart evalúa los
  // argumentos antes de la llamada) y la caché pagaba la
  // construcción entera aunque sirviera la copia guardada.
  Widget obtener(
      String clave, Object version, Widget Function() construir) {
    final previa = _cache[clave];
    if (previa != null && previa.version == version) return previa.widget;
    final candidato = construir();
    _cache[clave] = (version: version, widget: candidato);
    return candidato;
  }

  void limpiar() => _cache.clear();
}

/// 1.32 «Mostrador Táctico»: la pestaña de cada sección de la
/// ficha (plano consolidado §4.2). E3-F (F-A ·
/// REDISENO_FICHA_TARJETAS §1.4): las pestañas se renombran
/// a lo que contienen — 0 «El cliente» · 1 «Progreso» ·
/// 2 «App y gestión» — y lo administrativo (Congelación,
/// Acciones, Panel del dueño) vive en la 2, junto al Acceso
/// App; la pestaña 0 abre con el bloque de información.
/// 1.51 (B2a-10, palabra de Jc 2026-12-15): la 0 pasa a
/// «Cliente y pagos» y la 1 a «Medidas y fotos» (la 2 se
/// queda «App y gestión»); solo cambian los nombres — el
/// reparto de secciones es el de ca7d2707.
/// Las tarjetas con clase propia se reconocen por tipo;
/// las genéricas, por su rótulo (la composición de
/// _seccionesCrudas es fija y los rótulos son estables).
/// La foto personal va como sección suelta tras el bloque
/// de información y viaja con él a «Cliente y pagos»; la
/// galería de Fotos de Progreso (G-23) es sección propia
/// tras las medidas y va a Progreso (Oleada 2, Fase 1 —
/// desviación 2 de Argón).
/// 1.34 Campo 2 (B-1): marcador de fin de la cabecera fija
/// de la ficha. Separa lo siempre visible (identidad +
/// Editar/Vender) de las secciones de las pestañas; no
/// pinta nada y nunca llega a una lista: el build lo usa
/// de corte y lo descarta. Sustituye al corte histórico
/// sobre SeccionQueFaltaFicha, que ataba la cabecera a la
/// posición de «Qué le falta» e impedía que la pestaña
/// «Pagos y Notas» abriera por Membresía e Historial (lo
/// importante primero, orden de campo de Jc 2026-11-14).
class _FinCabeceraFicha extends StatelessWidget {
  const _FinCabeceraFicha();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 1.38 (G13, campo 2026-11-20): tarjeta PLEGABLE de la
/// ficha — la puerta de lo ocasional. Jc: la ficha «está
/// sobresaturada y ha dejado de ser práctica». Lo diario
/// va abierto y primero; lo de consulta ocasional vive
/// tras esta puerta: cerrada enseña solo su cabecera
/// (icono, título y el resumen de su estado) y abierta
/// despliega el contenido de siempre con AnimatedSize.
/// Ningún dato desaparece: cambia de sitio y gana una
/// puerta evidente (regla de diseño de la casa: lo
/// ocasional va plegado, con el estado resumido).
class _TarjetaPlegableFicha extends StatefulWidget {
  final IconData icono;
  final String titulo;

  /// El estado resumido que se lee con la tarjeta
  /// cerrada (p. ej. el teléfono en Información
  /// personal). Null = sin resumen.
  final String? resumen;

  /// La pestaña a la que pertenece la sección (la
  /// resuelve pestanaDeSeccionFicha por este campo,
  /// como hace con las clases propias).
  final int pestana;

  final Widget hijo;

  const _TarjetaPlegableFicha({
    super.key,
    required this.icono,
    required this.titulo,
    required this.hijo,
    this.resumen,
    this.pestana = 0,
  });

  @override
  State<_TarjetaPlegableFicha> createState() =>
      _TarjetaPlegableFichaState();
}

class _TarjetaPlegableFichaState
    extends State<_TarjetaPlegableFicha> {
  bool _abierta = false;
  bool _restaurada = false;

  // ARGON-RESTO-A (A4): el estado desplegado se respalda
  // en PageStorage (la tarjeta vive en un ListView.builder
  // y al reciclarse la fila el State se desmonta: sin
  // respaldo, la tarjeta se colapsaba sola al volver a
  // ella). La clave la pone cada puerta al instanciar
  // (PageStorageKey por tarjeta).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_restaurada) {
      _restaurada = true;
      final v = PageStorage.of(context).readState(context);
      if (v is bool) _abierta = v;
    }
  }

  void _alternar() {
    setState(() => _abierta = !_abierta);
    PageStorage.of(context).writeState(context, _abierta);
  }

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ARGON-RESTO-A (A2): la cabecera ya no reparte
          // el ancho entre título y resumen en dos mitades
          // rígidas (a 360 dp el título saltaba a 2 líneas
          // sin necesidad y el resumen se pegaba a él sin
          // separación): el resumen va como SUBTÍTULO bajo
          // el título en una sola columna expandida, la
          // cabecera garantiza 48 dp de alto táctil y el
          // estado se anuncia a accesibilidad (expanded).
          Semantics(
            // ARGON-FICHA-COMP (G13): la misma forma
            // que las cabeceras de mes del Historial
            // (136-510): botón expandible con nombre.
            button: true,
            expanded: _abierta,
            label: widget.titulo,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadio.sm),
                onTap: _alternar,
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: AppColores.naranja
                              .withValues(alpha: 0.12),
                          borderRadius:
                              BorderRadius.circular(AppRadio.sm),
                        ),
                        child: Icon(widget.icono,
                            size: 18,
                            color: AppColores.naranja),
                      ),
                      const SizedBox(width: AppEspacio.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(widget.titulo,
                                style: AppTexto.titulo),
                            if (widget.resumen != null)
                              Text(widget.resumen!,
                                  style: AppTexto.secundario
                                      .copyWith(
                                          color: AppColores
                                              .textoSecundario(
                                                  context)),
                                  maxLines: 1,
                                  overflow:
                                      TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppEspacio.xs),
                      AnimatedRotation(
                        turns: _abierta ? 0.5 : 0,
                        duration: AppMovimiento.resuelta(
                            context, AppMovimiento.corta),
                        child: Icon(Icons.expand_more_rounded,
                            size: 22,
                            color: AppColores.textoSecundario(
                                context)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: AppMovimiento.resuelta(
                context, AppMovimiento.corta),
            alignment: Alignment.topCenter,
            child: _abierta
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: AppEspacio.sm),
                      widget.hijo,
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 1.39 (H-09, Argón 1.38): ¿el estado del motor ya no
/// trae error que enseñar? Sin ErrorSync y sin aviso
/// corto no hay error vigente: la hoja de error no puede
/// seguir afirmando «No se pudo sincronizar» sobre un
/// estado limpio.
bool estadoSyncSinErrorHoja(SyncStatus s) =>
    s.lastError == null && s.avisoSyncCorto == null;

/// 1.39 (Argón M2-11): el juicio de éxito de la hoja de
/// error, UNIFICADO con el criterio que pinta el icono
/// que la abre: sin error vivo, sin aviso persistido y
/// sin variante de error del banner. Con solo
/// [estadoSyncSinErrorHoja], una fase de error sin
/// lastError (emisión ligera de progreso) hacía que la
/// hoja declarara éxito mientras el banner seguía en
/// error: dos superficies, dos verdades.
bool estadoSyncSinErrorParaHoja(SyncStatus s) =>
    estadoSyncSinErrorHoja(s) &&
    varianteBannerDe(s) != VarianteBanner.error;

/// ARGON-RESTO-A (A3): el cuerpo de la hoja «Error de
/// sincronización» de la barra compacta. Enseña el
/// DETALLE del error vigente — el mensaje y el «Qué
/// hacer:» que hasta la 1.37.1 vivían en el pie
/// desplegable del banner y que G10 dejó sin superficie
/// al plegar la cabecera — con las dos salidas directas:
/// «Reintentar» (el ciclo del motor) y «Ver qué quedó»
/// 1.41 (lote 1.41 · pieza 10, veredicto de campo de Jc
/// 2026-11-30): la banda de sync DE LA FICHA. Mientras
/// el motor está en curso (subiendo, descargando o con
/// fotos), la ficha enseña solo UNA LÍNEA FINA Y
/// TRANQUILA en el marco — 2 dp, sin tarjeta, sin
/// porcentaje y sin barra gruesa interrumpiendo el
/// contenido (la tarjeta «Descargando datos — 55 %…»
/// en mitad de la ficha era la pieza cazada en campo).
/// La sincronización se dice una vez y en el marco:
/// el detalle con palabras vive en el icono de sync de
/// la barra plegada y en el resto de estados, que
/// siguen siendo la banda de siempre (la tira de error
/// de 48 dp de G10 incluida). Fuera de curso, delega en
/// SyncBanner tal cual.
class _BandaSyncFicha extends StatelessWidget {
  // 1.50 (B2a-04): «Verificar con servidor» vive AQUÍ, con
  // su etiqueta — sale del AppBar, donde era un icono sin
  // texto que nadie sabía qué hacía.
  const _BandaSyncFicha(
      {super.key, this.onVerificar, this.verificando = false});

  final VoidCallback? onVerificar;
  final bool verificando;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: SyncEngine.instance.statusStream,
      initialData: SyncEngine.instance.currentStatus,
      builder: (ctx, snap) {
        final s = snap.data!;
        final enCurso = s.phase == SyncPhase.uploading ||
            s.phase == SyncPhase.downloading ||
            s.phase == SyncPhase.photos;
        if (!enCurso) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SyncBanner(),
              if (onVerificar != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: verificando ? null : onVerificar,
                    icon: verificando
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2))
                        : const Icon(Icons.cloud_sync_rounded,
                            size: 18),
                    label: const Text('Verificar con servidor'),
                  ),
                ),
            ],
          );
        }
        return Semantics(
          label: 'Sincronizando',
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.xs),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: s.progreso,
                minHeight: 2,
                backgroundColor:
                    AppColores.borde(context).withValues(alpha: 0.35),
                valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColores.info),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// (cierra la hoja y abre RepararSyncScreen: un solo
/// salto, no la tira repetida dentro de la hoja).
///
/// 1.39 (H-09): la hoja lee el estado VIVO, así que un
/// reintento exitoso la dejaba abierta afirmando «No se
/// pudo sincronizar» justo tras sincronizar (el literal
/// por defecto con el estado ya limpio). Ahora el
/// reintento espera al motor: si el estado queda limpio,
/// la hoja SE CIERRA; si el estado se limpia por otra
/// vía con la hoja abierta, enseña el éxito con su
/// «Cerrar» en vez del literal falso.
class _HojaErrorSyncFicha extends StatefulWidget {
  const _HojaErrorSyncFicha();

  @override
  State<_HojaErrorSyncFicha> createState() =>
      _HojaErrorSyncFichaState();
}

class _HojaErrorSyncFichaState extends State<_HojaErrorSyncFicha> {
  bool _reintentando = false;

  Future<void> _reintentar() async {
    if (_reintentando) return;
    setState(() => _reintentando = true);
    // 1.39 (Argón M2-11): try/finally — si run() lanzara,
    // el botón quedaba trabado en «Reintentando…» para
    // siempre.
    try {
      await SyncEngine.instance.run();
    } catch (_) {
      // El motor ya publica su fallo en el estado vivo;
      // la hoja lo pinta al salir del finally.
    } finally {
      if (mounted) {
        if (estadoSyncSinErrorParaHoja(SyncEngine.instance.currentStatus)) {
          Navigator.of(context).pop();
        } else {
          setState(() => _reintentando = false);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: SyncEngine.instance.statusStream,
      initialData: SyncEngine.instance.currentStatus,
      builder: (ctx, snap) {
        final s = snap.data!;
        final err = s.lastError;
        // H-09: estado limpio sin reintento en curso —
        // la hoja enseña el éxito, no el error que ya no
        // existe.
        // 1.39 (Argón M2-11): el juicio de éxito es el
        // unificado (_sinErrorParaHoja), el mismo criterio
        // del icono que abre la hoja.
        if (!_reintentando && estadoSyncSinErrorParaHoja(s)) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Ya se sincronizó: todo quedó al día.',
                style: AppTexto.cuerpo,
              ),
              const SizedBox(height: AppEspacio.md),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Cerrar'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
            ],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              // 1.39 (Argón M2-11): durante el reintento, el
              // cuerpo dice «Sincronizando…» — antes una
              // emisión ligera del motor (sin error vivo ni
              // aviso) lo dejaba caer al literal «No se pudo
              // sincronizar» mientras el botón decía
              // «Reintentando…»: la hoja se contradecía.
              _reintentando
                  ? 'Sincronizando…'
                  : err?.mensaje ??
                      s.avisoSyncCorto ??
                      'No se pudo sincronizar',
              style: AppTexto.cuerpo,
            ),
            if (err != null && err.accionTexto.isNotEmpty) ...[
              const SizedBox(height: AppEspacio.sm),
              Text('Qué hacer: ${err.accionTexto}',
                  style: AppTexto.secundario),
            ],
            if (err?.datosGuardadosLocalmente ?? false) ...[
              const SizedBox(height: AppEspacio.sm),
              const Text(
                'Tus cambios están guardados en este teléfono.',
                style: AppTexto.secundario,
              ),
            ],
            const SizedBox(height: AppEspacio.md),
            // 1.48 (F2A-03): «Reintentar» es la acción
            // PRIMARIA de la hoja de error (botón lleno) y
            // la secundaria dice destino y contenido: qué
            // quedó sin subir (015-04).
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _reintentando ? null : _reintentar,
                    icon: const Icon(Icons.refresh_rounded,
                        size: 18),
                    label: Text(
                        _reintentando ? 'Reintentando…' : 'Reintentar'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ),
                const SizedBox(width: AppEspacio.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      final nav = Navigator.of(ctx);
                      nav.pop();
                      nav.push(RutaIron(
                          builder: (_) =>
                              const RepararSyncScreen()));
                    },
                    icon: const Icon(Icons.build_rounded,
                        size: 18),
                    label: const Text('Ver qué quedó sin subir'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// 1.49 (A6a-14): envoltorio TIPADO de la tarjeta
/// «Marcas en la app»: declara su pestaña (1, Progreso)
/// como las clases propias, en vez de que
/// pestanaDeSeccionFicha la adivine buscando el rótulo en
/// el subárbol. Pinta exactamente a su hijo, sin añadidos.
class SeccionMarcasAppFicha extends StatelessWidget {
  final Widget hijo;
  const SeccionMarcasAppFicha({super.key, required this.hijo});

  @override
  Widget build(BuildContext context) => hijo;
}

int pestanaDeSeccionFicha(Widget w) {
  // 1.36 FICHA (136-194): reparto EXPLÍCITO por tipo para
  // toda sección con clase propia, no por caída por
  // defecto. E3-F (F-A): Congelación y Acciones van a
  // «App y gestión» (2) — ver su rama abajo. Solo las
  // tarjetas genéricas sin clase (Panel del dueño,
  // Marcas) siguen resolviéndose por su rótulo.
  if (w is TarjetaMedidas) return 1;
  if (w is SeccionFotosProgresoNube) return 1;
  if (w is SeccionAccesoAppFicha) return 2;
  // 1.38 (G13): las secciones plegadas declaran su
  // pestaña (el Panel del dueño plegado ya no es una
  // Tarjeta a este nivel y su rótulo no se busca).
  if (w is _TarjetaPlegableFicha) return w.pestana;
  // E3-F (F-A §1.4): Congelación y Acciones (con «A
  // papelera») SALEN de la pestaña del dinero: viven en
  // «App y gestión» (2), con lo administrativo — su
  // naturaleza. Hasta aquí iban a la 0 «por decisión»
  // (136-194); la decisión F-A la sustituye.
  if (w is SeccionCongelacionFicha) return 2;
  if (w is TarjetaAccionesCliente) return 2;
  if (w is SeccionQueFaltaFicha) return 0;
  // 1.50 (B2a-13): la foto personal vive en la pestaña 1,
  // tras las Fotos de Progreso (fotos por tarea).
  if (w is SeccionFotoPersonal) return 1;
  if (w is TarjetaHistorialFicha) return 0;
  // 1.41 (G41-FICHA): la rama de Resumen360Ficha se
  // retira con la clase (la banda muere; sus agregados
  // viven como líneas dentro de TarjetaHistorialFicha).
  // 1.49 (A6a-14): Marcas ya se resuelve por TIPO; la
  // búsqueda por rótulo queda solo como red para una
  // Tarjeta genérica construida fuera de _seccionesCrudas.
  // 1.50 (B2a-10): «Marcas en la app» va a la pestaña 2
  // (App y gestión) — es gestión de la cuenta del cliente
  // en su app, no progreso corporal.
  if (w is SeccionMarcasAppFicha) return 2;
  if (w is Tarjeta) {
    if (_subarbolDice(w.child, 'Panel del dueño')) return 2;
    if (_subarbolDice(w.child, 'Marcas en la app')) return 2;
    return 0;
  }
  // E3-F (F-A): la regla del Padding «Última medida:» se
  // retira con su tarjeta (la puerta a Progreso es el pie
  // de TarjetaMedidas, que ya clasifica a la 1 por tipo).
  return 0;
}

/// Busca un rótulo en el subárbol de widgets (solo lectura de
/// la configuración, sin montar nada): Text, ListTile y los
/// contenedores de un hijo o de varios.
bool _subarbolDice(Widget w, String texto, [int profundidad = 0]) {
  if (profundidad > 14) return false;
  if (w is Text) {
    final t = w.data ?? w.textSpan?.toPlainText() ?? '';
    if (t.contains(texto)) return true;
    return false;
  }
  if (w is ListTile) {
    for (final parte in [w.leading, w.title, w.subtitle, w.trailing]) {
      if (parte != null &&
          _subarbolDice(parte, texto, profundidad + 1)) {
        return true;
      }
    }
    return false;
  }
  if (w is Tarjeta) {
    return _subarbolDice(w.child, texto, profundidad + 1);
  }
  if (w is SingleChildRenderObjectWidget) {
    final h = w.child;
    return h != null && _subarbolDice(h, texto, profundidad + 1);
  }
  if (w is MultiChildRenderObjectWidget) {
    for (final h in w.children) {
      if (_subarbolDice(h, texto, profundidad + 1)) return true;
    }
  }
  return false;
}

/// v1.2.5: etiqueta legible del estado de incidencia.
String _estadoIncidencia(Object? estado) {
  return switch (estado) {
    'pendiente' => 'Pendiente',
    'en_revision' => 'En revisión',
    'resuelta' => 'Resuelta',
    // 1.48 (F2A-03): un estado futuro no mapeado recibe
    // una etiqueta SEGURA, como sexo («—») y método
    // («Otro»): nunca el código del servidor disfrazado
    // de texto (015-07).
    _ => 'Estado sin clasificar',
  };
}

/// 1.39 (Argón M2-07): la tarjeta de Incidencias de la
/// ficha, con su estado de expansión PROPIO. Antes era una
/// Tarjeta inline cuyo «expandir» mutaba un Set del State
/// de la ficha sin entrar en la versión de
/// CacheSeccionesFicha: la caché servía siempre la
/// instancia colapsada y la fila no se expandía jamás.
class TarjetaIncidenciasFicha extends StatefulWidget {
  final List<Map<String, dynamic>> incidencias;
  const TarjetaIncidenciasFicha({super.key, required this.incidencias});

  @override
  State<TarjetaIncidenciasFicha> createState() =>
      _TarjetaIncidenciasFichaState();
}

class _TarjetaIncidenciasFichaState
    extends State<TarjetaIncidenciasFicha> {
  /// 1.36 H-B1 (136-476): filas de incidencia expandidas.
  /// 1.50 (A6a-32): la expansión se clavea por ID de incidencia
  /// y se respalda en PageStorage (como _TarjetaPlegableFicha):
  /// al reciclarse la fila en el ListView, la incidencia ya no
  /// se colapsa sola.
  final Set<String> _expandidas = {};
  bool _expandidasRestauradas = false;

  String _claveIncidencia(Map<String, dynamic> inc, int k) =>
      '${inc['id'] ?? 'idx$k'}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_expandidasRestauradas) {
      _expandidasRestauradas = true;
      final v = PageStorage.of(context)
          .readState(context, identifier: 'tarjeta-incidencias-ficha');
      if (v is List) {
        _expandidas.addAll(v.map((e) => '$e'));
      }
    }
  }

  void _alternarIncidencia(String clave) {
    setState(() {
      if (!_expandidas.remove(clave)) {
        _expandidas.add(clave);
      }
    });
    PageStorage.of(context).writeState(context, _expandidas.toList(),
        identifier: 'tarjeta-incidencias-ficha');
  }

  @override
  Widget build(BuildContext context) {
    final incidencias = widget.incidencias;
    return Tarjeta(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Incidencias', style: AppTexto.titulo),
          const SizedBox(height: AppEspacio.sm),
          for (var k = 0; k < incidencias.length; k++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              // 1.36 H-B1 (136-476): la fila se toca y
              // EXPANDE — el texto completo se lee, no
              // queda cortado a 2 líneas.
              onTap: () =>
                  _alternarIncidencia(_claveIncidencia(incidencias[k], k)),
              leading: Icon(
                incidencias[k]['visibilidad'] == 'privada'
                    ? Icons.lock_rounded
                    : Icons.report_problem_rounded,
                size: 20,
                color: AppColores.textoSecundario(context),
              ),
              title: Text(
                  '${incidencias[k]['descripcion'] ?? ''}',
                  style: AppTexto.cuerpo,
                  maxLines: _expandidas
                          .contains(_claveIncidencia(incidencias[k], k))
                      ? null
                      : 2,
                  overflow: _expandidas
                          .contains(_claveIncidencia(incidencias[k], k))
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis),
              // 1.48 (F2A-03): la visibilidad se dice en
              // PALABRAS, no solo con el pictograma (015-02),
              // y la fila enseña que se puede expandir
              // (015-01).
              trailing: Icon(
                _expandidas.contains(_claveIncidencia(incidencias[k], k))
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 20,
                color: AppColores.textoSecundario(context),
              ),
              subtitle: Text(
                  // 1.25 T117 (F1-43): sin trocear antes de
                  // fmtFecha (que ya tolera cortos): un
                  // creada_en raro lanzaba RangeError en
                  // pleno build.
                  '${_estadoIncidencia(incidencias[k]['estado'])} · ${incidencias[k]['visibilidad'] == 'privada' ? 'Privada' : 'Visible para el cliente'} · ${fmtFecha(incidencias[k]['creada_en'] as String?)}',
                  style: AppTexto.secundario),
            ),
        ],
      ),
    );
  }
}

class FichaScreen extends StatefulWidget {
  final int clienteId;

  /// Bloque 1: si es true, al cargar la ficha abre directo el
  /// diálogo Editar (acción al deslizar en Buscar).
  final bool editarAlAbrir;

  /// T2 (Diseño Bloque 2): origen del Hero de la foto
  /// ('buscar' | 'listas'). La cabecera usa el tag de ESE
  /// origen; sin origen no hay vuelo.
  final String? origenHero;

  /// 1.28 (M4-B1): abrir la ficha YA en su sección «Acceso
  /// App» (el alta de acceso desde la pulsación larga de
  /// Listas o el menú rápido de Buscar aterriza aquí: la
  /// generación del PIN vive en esa sección, con las
  /// guardas de A8, no en una vía nueva).
  final bool irAAccesoAlAbrir;

  const FichaScreen(
      {super.key,
      required this.clienteId,
      this.editarAlAbrir = false,
      this.origenHero,
      this.irAAccesoAlAbrir = false});
  @override
  State<FichaScreen> createState() => _FichaScreenState();
}

class _FichaScreenState extends State<FichaScreen> {
  Map<String, dynamic>? _c;
  // Congelación 0.5 · Yunque B (YB-FLU-02): ¿tiene la pausa
  // NUEVA aprobada EN CURSO? Se lee del espejo local en
  // _cargar (en el teléfono de un entrenador el espejo está
  // prohibido y sale false: su vista no cambia, por diseño)
  // y manda sobre el badge VENCIDO y el botón de aviso,
  // igual que el congelado viejo.
  bool _enPausaCongelacion = false;
  // v1.10.0 (Bloque 2, D6): especial activa mensual + si existe
  // ALGÚN registro en tarifa_especial (para el fallback legacy).
  Map<String, dynamic>? _especialActiva;
  bool _tieneRegistroTarifa = false;
  // 1.28 (ítem fijo): versión de los datos locales de la
  // ficha. Sube en cada _cargar: es la versión base de TODAS
  // las secciones memoizadas (ver CacheSeccionesFicha). El
  // Plus residual y el acceso App ya NO viven aquí: son
  // widgets con estado propio (ficha_acceso_app.dart) y sus
  // respuestas ya no hacen setState de la pantalla entera.
  int _datosVersion = 0;
  final CacheSeccionesFicha _cacheSecciones = CacheSeccionesFicha();
  // 1.36 FICHA (136-206): memo de la pestaña decidida por
  // (clave, versión) de sección: un build sin cambio de
  // datos no re-recorre el subárbol de cada tarjeta para
  // re-decidir lo ya decidido.
  final Map<String, ({Object version, int pestana})> _pestanaMemoFicha =
      {};
  // 1.28 (M4-C3): scroll propio de la ficha perezosa — la
  // barra compacta se muestra cuando la cabecera ya salió
  // de pantalla (desplazamiento por encima del umbral).
  final ScrollController _scrollFicha = ScrollController();
  // 1.32 «Mostrador Táctico»: la ficha se reparte en 3
  // pestañas (Pagos y Notas · Progreso y Marcas · App
  // Clientes) con la cabecera FIJA arriba; cada pestaña
  // conserva su propio scroll (controlador propio +
  // PageStorageKey). La barra compacta sigue al controlador
  // de la pestaña activa.
  int _pestanaFicha = 0;
  // 1.36 FICHA (136-205): pestañas ya visitadas en esta
  // visita a la ficha — las no visitadas no se montan ni
  // cargan (la galería no dispara su RPC ni «App
  // Clientes» trabaja si se entra solo a cobrar); cada
  // una nace en su primera apertura.
  final Set<int> _pestanasVisitadasFicha = <int>{0};
  final ScrollController _scrollFicha2 = ScrollController();
  final ScrollController _scrollFicha3 = ScrollController();

  ScrollController get _scrollActivo => switch (_pestanaFicha) {
        1 => _scrollFicha2,
        2 => _scrollFicha3,
        _ => _scrollFicha,
      };
  bool _cabeceraCompacta = false;
  // 1.36 FICHA (136-225): la cascada de entrada ocurre
  // solo en la apertura de la ficha; pasado el primer
  // frame, toda sección que nazca (pestaña visitada
  // tarde, sección que entra por scroll) entra directa,
  // sin escalonarse a mitad de sesión.
  bool _cascadaInicialFicha = false;
  static const double _umbralCabeceraCompacta = 170;
  // 1.28 (M4-C2): secciones que YA animaron su entrada en
  // ESTA visita a la ficha: la entrada escalonada ocurre
  // una sola vez por sección, nunca al volver a ella.
  final Set<String> _seccionesAnimadas = <String>{};
  // 1.28 (M4-B1/B4): llave de la sección «Acceso App» para
  // poder desplazar la lista hasta ella (ensureVisible).
  final GlobalKey _claveSeccionAcceso = GlobalKey();
  // 1.30 (Oleada 10, FICHA-12): llave de la tarjeta de
  // medidas: el pendiente «sin medición» de «qué le
  // falta» desplaza hasta ella (donde la medición se
  // registra) en vez de abrir Progreso — Progreso queda
  // con una sola puerta, el pie de esta tarjeta (E3-F).
  final GlobalKey _claveSeccionMedidas = GlobalKey();
  // E3-F (F-A §1.4): llave de la tarjeta de Incidencias —
  // el aviso ámbar que sube bajo la cabecera desplaza
  // hasta su detalle, tras el Historial.
  final GlobalKey _claveSeccionIncidencias = GlobalKey();
  bool _fueAAcesso = false;
  // 1.28 (M4-B3): las mediciones que _cargar ya leyó para
  // el resumen se REUTILIZAN como dato inicial de la
  // tarjeta de medidas (antes la tarjeta reescaneaba el
  // espejo entero por su cuenta: dos escaneos completos
  // por apertura de ficha, R3M4-H6).
  // 1.39 (Argón M2-08): anulable a propósito — null = la
  // lectura de mediciones FALLÓ y la tarjeta de medidas
  // debe cargar por sí misma (y enseñar su propio estado);
  // una lista vacía afirmaría «Sin medidas» sin saberlo.
  List<Map<String, dynamic>>? _medicionesFicha;
  // 1.28 (M4-B4): fecha de la medición más reciente (de
  // cualquier métrica) para el pendiente «sin medición».
  DateTime? _ultimaMedicionFecha;
  List<Map<String, dynamic>> _pagos = [];
  List<Map<String, dynamic>> _suplementos = [];
  // 1.50 (A6a-17 · ADJ-150-11): banderas de «desconocido» de la
  // carga — un fallo de lectura local NO es un vacío: tarifa,
  // fiado, congelación y suplementos degradan por sección con
  // triestado (como _medicionesFicha) en vez de afirmar
  // 0 ventas / sin deuda / sin pausa.
  bool _suplementosError = false;
  // 20×20 T3 · S03-14: la reserva viva no se pudo
  // COMPROBAR en esta carga (su lectura falló) — no es
  // lo mismo que «no hay reserva».
  bool _reservaDesconocida = false;
  bool _tarifaDesconocida = false;
  bool _fiadoDesconocido = false;
  bool _congelacionDesconocida = false;
  // v1.2.5 (#10): incidencias relacionadas con el cliente.
  List<Map<String, dynamic>> _incidencias = [];
  File? _foto;

  /// FOTO-IMPL-4: estado de confirmación de la foto vigente
  /// en el servidor ('en_cola' | 'subiendo' | 'confirmando'
  /// | 'error'); null = confirmada o sin foto en la cola.
  /// Alimenta la etiqueta sobre la foto de la cabecera: la
  /// ficha deja de enseñar como definitiva una foto que el
  /// servidor aún no aplicó.
  String? _estadoFoto;

  /// Etapa 4 · F2: generación de la foto mostrada. La carga en
  /// segundo plano captura el valor y solo aplica su resultado si
  /// no cambió: eliminar o reemplazar la foto lo incrementa y una
  /// descarga vieja ya no puede resucitar la foto anterior.
  int _fotoGen = 0;

  /// Generación de carga de la ficha: cada _cargar la
  /// incrementa y el enriquecimiento de red solo aplica su
  /// resultado si su generación sigue siendo la vigente (una
  /// respuesta tardía no pisa una recarga más nueva).
  int _cargaGen = 0;
  bool _verificando = false;
  // P-GES-34 (1.48): la guardia ÚNICA de acciones sensibles
  // de la ficha es GuardiaAccionSensible (clientes_cli.dart)
  // y TODAS las acciones sensibles pasan por ESTA instancia:
  // vender, cobrar/renovar, corregir pago, regalar, cortesía,
  // congelar — y las demás acciones de estado que ya
  // compartían guarda desde GES-09 (papelera, Cuenta a la
  // Casa, protegido). Una segunda pulsación mientras
  // cualquier acción sensible corre se ignora, y la bandera
  // se libera siempre en finally (dentro de la guardia).
  // Sustituye a las banderas por acción que vivían aquí
  // (_actuandoFicha de GES-09, _cobroDialogoEnCurso,
  // _regaloEnCurso, _cortesiaEnCurso), retiradas con esta
  // adopción: no quedan dos mecanismos vivos para lo mismo.
  // (La foto conserva su _fotoDialogoEnCurso: no es una
  // acción sensible de la pieza y la bandera también pinta
  // su botón deshabilitado, papel que la guardia no tiene.)
  final GuardiaAccionSensible _guardiaAcciones =
      GuardiaAccionSensible();

  /// Envoltorio de vuelo único compartido: adapta los flujos
  /// `void` de la ficha a la guardia única de P-GES-34.
  /// Completar el flujo = desenlace confirmado; una
  /// excepción la convierte la guardia en fallo y aquí se
  /// NOMBRA con textoDesenlaceAccion (antes la excepción
  /// quedaba muda tras liberar la bandera por acción). La
  /// pulsación rechazada por reentrada devuelve null y no
  /// hace nada, como hacían las banderas retiradas.
  Future<void> _conGuardaFicha(Future<void> Function() flujo) async {
    final desenlace = await _guardiaAcciones.ejecutar(() async {
      await flujo();
      return DesenlaceAccion.confirmado;
    });
    if (desenlace == DesenlaceAccion.fallo && mounted) {
      mostrarSnack(
          context, textoDesenlaceAccion(DesenlaceAccion.fallo),
          significado: SignificadoChip.error);
    }
  }
  // 1.25 T18: la primera carga local ya terminó. Sin esto,
  // «cargando» y «el cliente no está en este teléfono» eran
  // el mismo estado (c == null) y un cliente borrado o
  // enviado a la papelera desde otro equipo dejaba la
  // ficha girando para siempre, como si la app se trabara.
  bool _cargaLocalTerminada = false;
  // 1.39 (Argón M2-08): la carga local FALLÓ (BD ilegible):
  // la ficha pinta error + «Reintentar», no el esqueleto
  // eterno ni vacíos falsos.
  bool _errorCargaFicha = false;
  // v1.3.3 (Argón spec 2): regalo de cumpleaños del año en curso, si ya
  // se otorgó. Candado anual + botón "Reenviar WhatsApp".
  Map<String, dynamic>? _regaloAnio;
  // 1.32 (Oleada 2, Fase 3 — Momento 2C): la reserva
  // viva del cliente en el espejo local, para el aviso
  // de cabecera; null = ninguna (o aún no cargada).
  ReservaVista? _reservaViva;
  // Argón Clientes #6: deuda de fiado del cliente (la ficha no
  // la mostraba en ningún lado; el Estado de cuenta sí).
  Map<String, double> _fiadoPendiente = const {};
  // v1.8.0: historial de servicios por dosis del cliente.
  List<Map<String, dynamic>> _serviciosHist = [];
  // Bloque 1: filtro de la línea de tiempo ('todo' | 'pagos' | 'ventas').
  String _filtroHistorial = 'todo';
  // 1.29 (FB-03 · D-B1-04): el historial abre con la muestra
  // reciente (10 pagos / 20 ventas de suplementos); «Ver pagos
  // anteriores» lo amplía a todo el espejo local. La bandera
  // forma parte de la versión memoizada de la tarjeta.
  bool _historialCompleto = false;
  bool _cargandoHistorialCompleto = false;
  // 1.29 (FB-04 · D-B1-03): foto VERIFICADA para «qué le
  // falta» con el criterio completo (intención registrada,
  // foto en el servidor o archivo en pantalla); null = aún
  // no verificado y el pendiente «sin foto» no se afirma.
  bool? _tieneFotoVerificado;
  // D-13 (1.21): entradas del historial y resumen de pagos,
  // precalculados en _cargar (antes se reconstruían, ordenaban
  // y recorrían en CADA build de la ficha).
  List<Map<String, dynamic>> _entradasCache = [];
  // 1.49 (A6a-03): la lista COMPLETA de pagos de la última
  // carga (la muestra de 10 vive en _pagos): _cargarInterno
  // ya la pagó entera (último pago y conciliar la recorren)
  // y _verHistorialCompleto la reutiliza en vez de repetir
  // el mismo escaneo de 100000.
  List<Map<String, dynamic>>? _pagosCompletosCache;
  // E3-F (F-A §1.4): el campo _ultimaMedida (1.25 T57) se
  // retira con su tarjeta — la última medida vive en la
  // tarjeta de Medidas, que abre la pestaña «Medidas y
  // fotos» (1.51, B2a-10).

  // 1.49 (A6a-09): metodoTop SALE del registro — se
  // calculaba en cada carga y ningún código lo leía desde
  // la 1.41 (G41-FICHA: el «método preferido» ya no se
  // pinta). Quedan n y total, que sí alimentan la línea
  // «Cuotas (histórico)».
  ({int n, double total}) _resumenPagos = (n: 0, total: 0);
  // 1.30 FICHA-05: comprado de por vida (suplementos +
  // servicios) para la línea del Resumen 360.
  // 1.41 (G41-FICHA): alimenta la línea «Compras
  // (histórico)» dentro de la tarjeta del Historial.
  ({double cup, double usd}) _compradoVida = (cup: 0, usd: 0);

  /// 1.41 (G41-FICHA): las líneas de histórico de por
  /// vida que viven DENTRO de la tarjeta del Historial,
  /// bajo su título y con el alcance declarado — lo que
  /// sobrevive de la banda Resumen360Ficha (que muere
  /// como tarjeta). Regla anti-duplicidad de la
  /// adjudicación: si el histórico coincide con el
  /// ÚNICO grupo de mes visible (mismo conteo y misma
  /// suma), la línea no nace — el grupo ya lo dice. La
  /// comparación es contra los totales de por vida: si
  /// la muestra reciente no los cubre, los números no
  /// coinciden y la línea nace (el sentido seguro).
  /// «Compras» nace aunque no haya pagos de mensualidad
  /// (cura N7: Casa y compradores sueltos).
  List<String> _lineasHistoricoFicha() {
    final grupos = gruposHistorialPorMes(
        _entradasCache.where((e) => e['tipo'] != 'fiado').toList());
    final unico = grupos.length == 1 ? grupos.first : null;
    final lineas = <String>[];
    final r = _resumenPagos;
    if (r.n > 0) {
      final duplica = unico != null &&
          unico.nPagos == r.n &&
          unico.sumaPagos == r.total;
      if (!duplica) {
        lineas.add('Cuotas (histórico): ${r.n} '
            'pago${r.n == 1 ? '' : 's'} · ${fmtMonto(r.total)} CUP');
      }
    }
    final cv = _compradoVida;
    if (cv.cup > 0 || cv.usd > 0) {
      final duplica = unico != null &&
          unico.sumaVentasCup == cv.cup &&
          unico.sumaVentasUsd == cv.usd;
      if (!duplica) {
        // N141-02-05: la composición vive en
        // textoComprasHistoricoFicha — solo las monedas
        // con importe, nada de «0 CUP · 25 USD».
        lineas.add(
            textoComprasHistoricoFicha(cup: cv.cup, usd: cv.usd));
      }
    }
    return lineas;
  }
  // 1.25 T15: el último pago REAL (sin cortesía): de él
  // salen la fila «Último pago», el «Tipo» y el arranque de
  // la barra del período. Antes salían del movimiento más
  // reciente y un regalo de cumpleaños (0 CUP) los tapaba.
  Map<String, dynamic>? _ultimoPagoReal;
  // 1.30 (Oleada 10, FICHA-11): la transferencia por
  // conciliar más reciente del cliente, resuelta en
  // _cargar desde la misma lista de pagos: la anuncian
  // la tarjeta de Membresía y la barra compacta.
  Map<String, dynamic>? _ultimaTransferenciaPorConciliar;
  // Bloque 1: ya se abrió Editar por editarAlAbrir (una sola vez).
  bool _editoAlAbrir = false;

  @override
  void initState() {
    super.initState();
    // 1.28 (M4-C3): la barra compacta solo cambia de estado
    // al cruzar el umbral — setState únicamente en el cruce.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cascadaInicialFicha = true;
    });
    _scrollFicha.addListener(_alMoverScrollFicha);
    _scrollFicha2.addListener(_alMoverScrollFicha);
    _scrollFicha3.addListener(_alMoverScrollFicha);
    // 1.39 (G4, adjudicación H1 nº 6): precarga del listado
    // de fotos de progreso en la nube al abrir la ficha
    // (solo dueño, como la sección): cuando la sección se
    // monte, consume el resultado en vuelo en vez de
    // esperar su propia llamada. Sin fotos o con fallo, la
    // sección se comporta como siempre.
    if (AuthService().isOwner) {
      PrecargaFotosProgreso.precargar(widget.clienteId);
    }
    _cargar();
  }

  @override
  void dispose() {
    _scrollFicha.removeListener(_alMoverScrollFicha);
    _scrollFicha2.removeListener(_alMoverScrollFicha);
    _scrollFicha3.removeListener(_alMoverScrollFicha);
    _scrollFicha.dispose();
    _scrollFicha2.dispose();
    _scrollFicha3.dispose();
    super.dispose();
  }

  // 1.50 (A6a-28): retorno programático de la cabecera en
  // curso — durante su animación el listener NO repliega.
  bool _desplegandoCabecera = false;

  void _alMoverScrollFicha() {
    // 1.50 (A6a-28): mientras _desplegarCabeceraFicha anima el
    // retorno a 0, el offset aún supera el umbral y el listener
    // volvía a plegar lo desplegado: parpadeo. Se ignora el
    // repliegue hasta que la animación termina.
    if (_desplegandoCabecera) return;
    final activo = _scrollActivo;
    if (!activo.hasClients) return;
    // 1.36 FICHA (136-209): histéresis del pliegue — se
    // pliega al cruzar 170: oscilar junto a un umbral
    // único ya no hace «respirar» la cabecera.
    // 1.39 (CAMPO, hallazgo de Jc sobre la 1.38): el
    // despliegue ya NO es «bajo 120»: la cabecera solo se
    // despliega al volver del todo arriba (offset ~0) Y
    // con recorrido por debajo (maxScrollExtent > 0).
    // Con el umbral en 120, una pestaña de contenido
    // corto (la de «App Clientes»: su recorrido total es
    // menor que el pliegue de la cabecera, ~325 dp) caía
    // en una cinta sin fin: arrastrar cruzaba 170 y
    // plegaba la cabecera → el viewport crecía y el
    // recorrido de la lista se reducía (hasta cero si el
    // contenido cabía entero ya plegada) → la posición
    // quedaba en sobredesplazamiento y el muelle de la
    // física elástica la devolvía hacia arriba → al
    // cruzar 120 la cabecera se desplegaba y el
    // contenido volvía a quedar fuera de la vista. El
    // usuario solo veía la pantalla «estirarse» sin
    // bajar jamás (reproducido en test de costura a
    // 360×800: tras 6 arrastres la posición volvía a
    // ~0/439 y el último bloque nunca se alcanzaba).
    // Con la regla nueva: si el contenido cabe entero
    // con la cabecera plegada (recorrido 0), la cabecera
    // SE QUEDA plegada y todo el contenido queda
    // visible y alcanzable — nada se esconde; si queda
    // recorrido, el fondo de la lista (cualquier máximo
    // > 0) sostiene la cabecera plegada; y la cabecera
    // completa vuelve al llegar arriba del todo con
    // contenido por debajo, como en las cabeceras
    // plegables estándar. En una pestaña cuyo contenido
    // cabe entero plegada, Editar/Vender (fila de la
    // cabecera completa) se alcanza desde la parte alta
    // de cualquier pestaña con recorrido.
    final pos = activo.position;
    final mostrar = _cabeceraCompacta
        ? (activo.offset > 0.5 || pos.maxScrollExtent <= 0.5)
        : activo.offset > _umbralCabeceraCompacta;
    if (mostrar != _cabeceraCompacta && mounted) {
      setState(() => _cabeceraCompacta = mostrar);
    }
  }

  /// Fase 1 (DIS-01) = Corte B de Argón (B-2): ÚNICA puerta
  /// de cambio de pestaña de la ficha. La cabecera plegable
  /// se alimenta del listener de scroll, que solo corre al
  /// mover la lista ACTIVA: al cambiar de pestaña hay que
  /// reevaluarla contra el offset de la pestaña nueva — si
  /// no, la compacta de la pestaña anterior sobrevivía con
  /// la nueva arriba del todo (y con la física de Android
  /// ningún gesto la desplegaba sin bajar y volver a subir).
  /// El postFrame cubre el caso de que el ListView de la
  /// pestaña nueva aún no tenga clientes en este frame.
  void _alCambiarPestanaFicha(int i) {
    if (i == _pestanaFicha) return;
    setState(() {
      _pestanaFicha = i;
      _pestanasVisitadasFicha.add(i);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 1.39 (Argón M2-06, residual): si la lista de la
      // pestaña nueva aún no tiene clientes en este frame
      // (primera visita: nace perezosa), la reevaluación
      // se reintenta un frame más — sin el reintento, la
      // compacta heredada sobrevivía sobre una pestaña
      // que estaba arriba del todo.
      if (!_scrollActivo.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _alMoverScrollFicha();
        });
        return;
      }
      _alMoverScrollFicha();
    });
  }

  /// 1.39 (Argón M2-06, residual): tocar la barra compacta
  /// DESPLIEGA la cabecera completa. La regla de scroll
  /// (CAMPO 1.39) la mantiene plegada en pestañas cortas
  /// para no caer en la cinta sin fin, pero el usuario no
  /// tenía ninguna puerta manual para recuperar Editar /
  /// Vender sin cambiar de pestaña: el toque sube la
  /// lista arriba del todo — donde la propia regla
  /// sostiene la cabecera desplegada — y la despliega.
  void _desplegarCabeceraFicha() {
    if (!_cabeceraCompacta) return;
    setState(() => _cabeceraCompacta = false);
    final activo = _scrollActivo;
    if (activo.hasClients && activo.offset > 0.5) {
      // 1.50 (A6a-28): la bandera cubre TODA la animación; el
      // listener la respeta y no repliega a mitad de camino.
      _desplegandoCabecera = true;
      activo
          .animateTo(
            0,
            // 1.35 (UI-13): retorno de la cabecera al desplegar
            // — no es una transición entre estados: fuera de
            // los tokens (250 ms no es corta/media/larga).
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          )
          .whenComplete(() => _desplegandoCabecera = false);
    }
  }

  /// 1.28 (M4-B1/B4/C3): desplaza la ficha hasta la sección
  /// «Acceso App». Si la sección aún no se ha construido
  /// (lista perezosa: está muy abajo), primero se va al
  /// final para forzar su construcción y luego se ajusta
  /// con ensureVisible.
  Future<void> _irASeccionAcceso() =>
      _desplazarASeccion(_claveSeccionAcceso, pestana: 2);

  /// 1.30 (Oleada 10, FICHA-12): desplaza la ficha hasta
  /// la sección de la [clave] (el mecanismo nació para
  /// «Acceso App» en la 1.28 y hoy lo comparte la tarjeta
  /// de medidas). Si la sección aún no se ha construido
  /// (lista perezosa: está muy abajo), primero se va al
  /// final para forzar su construcción y luego se ajusta
  /// con ensureVisible.
  Future<void> _desplazarASeccion(GlobalKey clave,
      {int? pestana}) async {
    // 1.32: si la sección vive en OTRA pestaña, primero se
    // cambia de pestaña y se espera a que monte.
    if (pestana != null && pestana != _pestanaFicha && mounted) {
      _alCambiarPestanaFicha(pestana);
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final ctxSeccion = clave.currentContext;
    // 1.36 FICHA (136-220): «Reducir movimiento» también
    // en los desplazamientos programados de la ficha.
    // 1.50 (A6a-30): la preferencia se lee del contexto
    // PROPIO antes de forzar la construcción de la sección:
    // el de la sección es null justo cuando hay que
    // construirla, y entonces la duración cero nunca aplicaba.
    final reducirMovimiento =
        MediaQuery.disableAnimationsOf(context);
    final durDesplazar =
        reducirMovimiento ? Duration.zero : AppMovimiento.larga;
    if (ctxSeccion != null) {
      await Scrollable.ensureVisible(
        ctxSeccion,
        // 1.35 (UI-13): duración por el token.
        duration: durDesplazar,
        curve: Curves.easeOut,
        alignment: 0.05,
      );
      return;
    }
    if (!_scrollActivo.hasClients) return;
    await _scrollActivo.animateTo(
      _scrollActivo.position.maxScrollExtent,
      duration: durDesplazar,
      curve: Curves.easeOut,
    );
    if (!mounted) return;
    final ctx2 = clave.currentContext;
    if (ctx2 != null) {
      await Scrollable.ensureVisible(
        ctx2,
        // 1.50 (A6a-30): el segundo ensureVisible respeta la
        // misma preferencia (antes siempre duración media).
        duration:
            reducirMovimiento ? Duration.zero : AppMovimiento.media,
        curve: Curves.easeOut,
        alignment: 0.05,
      );
    }
  }

  /// 1.39 (Argón M2-08): la carga de la ficha ya no puede
  /// morir en silencio: cualquier fallo de la cadena local
  /// (BD bloqueada o corrupta) dejaba el esqueleto girando
  /// para siempre. La envoltura registra y levanta el
  /// estado de error; el build pinta EstadoError con
  /// «Reintentar».
  Future<void> _cargar() async {
    try {
      await _cargarInterno();
      if (mounted && _errorCargaFicha) {
        setState(() => _errorCargaFicha = false);
      }
    } catch (e) {
      AppLog.error('ficha', 'cargar_fallo', d: '$e');
      if (mounted) setState(() => _errorCargaFicha = true);
    }
  }

  Future<void> _cargarInterno() async {
    final gen = ++_cargaGen;
    // 1.50 (A6a-21): la generación de foto se invalida AL
    // INICIO de la carga, no al llegar al bloque de foto:
    // cualquier descarga en vuelo de la carga anterior queda
    // vieja desde ya, también si esta carga acaba ocultando
    // la foto (antes el ++ solo ocurría dentro del bloque y
    // tras los awaits locales: ventana de resurrección).
    _fotoGen++;
    final c = await clientePorId(widget.clienteId);
    // G#16 (Hy4): UNA sola lectura de pagos, sin recorte:
    // el historial pinta los 10 primeros de esta misma
    // lista (pagosDe aplica el tope al final, tras
    // ordenar: el recorte de 10 es take(10) de la lista
    // completa, idéntico) y el último pago real y la
    // transferencia por conciliar se buscan en la lista
    // COMPLETA — con más de 10 pagos, una transferencia
    // accionable más atrás quedaba fuera del recorte y
    // el botón Conciliar desaparecía de la ficha aunque
    // hubiera algo que conciliar. (Dos lecturas hacían
    // el mismo escaneo completo: pagosDe no limita en
    // SQL desde 1.32 H-NULL-2.)
    final pagosCompletos =
        await pagosDe(widget.clienteId, limit: 100000);
    final pagos = pagosCompletos.take(10).toList();
    _pagosCompletosCache = pagosCompletos;
    // 1.25 T14: totales de por vida (sin el recorte de 10).
    final totalesVida = await totalesPagosCliente(widget.clienteId);
    // 1.25 T15: último pago real (la lista viene ordenada
    // por fecha descendente: el primero que no es cortesía).
    Map<String, dynamic>? ultimoReal;
    for (final p in pagosCompletos) {
      if (p['metodo'] != 'cortesia') {
        ultimoReal = p;
        break;
      }
    }
    // 1.30 (Oleada 10, FICHA-11): la transferencia por
    // conciliar más reciente (la lista ya viene por
    // fecha descendente).
    final ultimaTransfPorConciliar =
        ultimaTransferenciaPorConciliar(pagosCompletos);
    final suplementosTri = await _suplementosDe(widget.clienteId);
    final suplementos = suplementosTri.datos;
    final serviciosHist = await servicios_svc
        .historialServiciosCliente(widget.clienteId);
    // 1.30 FICHA-05: comprado de por vida para el Resumen
    // 360. La lista de la línea de tiempo viene recortada
    // a 20 ventas: si se llenó, el total se calcula con la
    // lista sin recorte (si no, «de por vida» mentiría
    // justo en los clientes que más compran).
    final suplementosVidaTri = suplementos.length >= 20
        ? await _suplementosDe(widget.clienteId, sinLimite: true)
        : null;
    final suplementosVida = suplementosVidaTri?.datos ?? suplementos;
    final suplementosOk =
        suplementosTri.ok && (suplementosVidaTri?.ok ?? true);
    final compradoVida =
        totalesCompradoVida(suplementosVida, serviciosHist);
    // v1.10.0 (Bloque 2, D6): especial activa + existencia de
    // registros (tolerante: si la tabla aún no existe en algún
    // entorno de test viejo, la ficha igual abre).
    Map<String, dynamic>? especialActiva;
    var tieneRegistro = false;
    // 1.50 (A6a-17): si la lectura de tarifa FALLA, no se afirma
    // «sin tarifa especial»: queda marcada desconocida.
    var tarifaDesconocida = false;
    try {
      especialActiva =
          await tarifaActivaPara(widget.clienteId, 'mensual');
      tieneRegistro =
          await tieneAlgunRegistroTarifa(widget.clienteId);
    } catch (_) {
      tarifaDesconocida = true;
    }
    // 17/25 (1.19): el Plus residual se consulta en
    // _enriquecerDesdeServidor, DESPUÉS de pintar. Antes vivía
    // aquí como un await más de la cadena y, sin conexión, la
    // RPC (sin timeout) no devolvía nunca: la ficha se quedaba
    // en el spinner para siempre aunque el cliente estuviera
    // en la BD local (reporte de campo de Jc, 2026-11-02:
    // «error gravísimo»). La ficha es offline-first: pinta con
    // el espejo local y la red solo enriquece.
    // v1.2.5 (#10): incidencias relacionadas (respeta visibilidad).
    final incidencias = await LocalDb.instance.incidenciasRelacionadas(
        'cliente', widget.clienteId,
        soloCompartidas: !AuthService().isAdmin);
    // v1.3.3 (Argón spec 2): ¿ya se regaló este año?
    final regaloAnio =
        await _regaloDelAnio(widget.clienteId, filaCliente: c);
    // Argón Clientes #6: deuda de fiado viva (tolerante).
    // 1.50 (A6a-17): tolerante en la PINTURA, no en la verdad:
    // si la lectura falla, la deuda queda DESCONOCIDA, no cero.
    var fiadoPend = <String, double>{};
    var fiadoDesconocido = false;
    try {
      fiadoPend = await LocalDb.instance
          .fiadoPendienteDeCliente(widget.clienteId);
    } catch (_) {
      fiadoDesconocido = true;
    }
    // 1.25 T57: última medida con peso, del espejo local
    // (tolerante: sin espejo, la fila-resumen no sale).
    // 1.28 (M4-B3/B4): la lista COMPLETA se conserva — es
    // el dato inicial de la tarjeta de medidas (que ya no
    // reescanea el espejo) y de ella sale la fecha de la
    // medición más reciente para «qué le falta».
    // 1.39 (Argón M2-08): si la lectura falla, queda null
    // (no []): la tarjeta de medidas recibe null y carga
    // por sí misma en vez de afirmar «Sin medidas».
    List<Map<String, dynamic>>? medicionesFicha;
    DateTime? ultimaMedicionFecha;
    try {
      final lista =
          await medicionesClienteLocal(widget.clienteId);
      medicionesFicha = lista;
      for (final m in lista) {
        final f =
            DateTime.tryParse('${m['fecha_medicion'] ?? ''}');
        if (f != null &&
            (ultimaMedicionFecha == null ||
                f.isAfter(ultimaMedicionFecha))) {
          ultimaMedicionFecha = f;
        }
      }
    } catch (_) {}
    // 1.29 (FB-04 · D-B1-03): la foto VERIFICADA de «qué le
    // falta», resuelta con lecturas locales ANTES de pintar
    // y con el criterio completo (la intención registrada
    // manda; si no, el foto_storage del espejo). El archivo
    // en memoria por sí solo ya no es el criterio: marcaba
    // «Sin foto» a quien la tenía registrada en el servidor
    // sin descargar en este teléfono.
    bool? tieneFotoVerificado;
    // 1.49 (A6a-08): la intención de foto leída para el
    // verificado se reutiliza en el bloque de foto de esta
    // misma carga (antes ultimaIntencionFoto se leía dos
    // veces por apertura). Solo vale si la lectura salió
    // bien; si falló, el bloque de foto conserva su
    // reintento acotado de siempre.
    String? intencionFotoCarga;
    var intencionFotoCargaOk = false;
    if (c != null) {
      // Semántica de _tieneFoto() con la fila fresca: la
      // intención manda; si no hay intención, manda el
      // foto_storage; sin ninguna fuente con foto, no hay
      // foto (false, y el pendiente SÍ se afirma). Sin
      // resolver solo queda el null de antes de cargar.
      final storageOk =
          '${c['foto_storage'] ?? ''}'.trim().isNotEmpty;
      try {
        final intencion = await LocalDb.instance
            .ultimaIntencionFoto(widget.clienteId);
        intencionFotoCarga = intencion;
        intencionFotoCargaOk = true;
        tieneFotoVerificado = intencion == 'eliminar'
            ? false
            : (intencion == 'poner' || storageOk);
      } catch (_) {
        // 20×20 T3 · S03-13: si la lectura de la intención
        // FALLA, el verificado queda SIN VERIFICAR (null)
        // — antes caía a `storageOk` y afirmaba con/sin
        // foto con un alta o un borrado pendiente sin
        // leer.
        tieneFotoVerificado = null;
      }
    }
    // Congelación 0.5 · Yunque B (YB-FLU-02): pausa NUEVA en
    // curso, del espejo local (lectura local: no es una RPC
    // y no viola la regla de pintar offline-first). Tolerante:
    // si la lectura falla, la ficha abre como siempre.
    var enPausaCongelacion = false;
    // 1.50 (A6a-17): el triestado de deClienteTri ya no se
    // descarta: ok=false (o excepción) = pausa DESCONOCIDA,
    // no «sin congelación».
    var congelacionDesconocida = false;
    if (c != null) {
      try {
        final rCong = await CongelacionesService.instance
            .deClienteTri(widget.clienteId);
        if (!rCong.ok) {
          congelacionDesconocida = true;
        } else {
          enPausaCongelacion = clienteCongeladoEnCurso(
              rCong.datos, widget.clienteId, ahoraHabana());
        }
      } catch (_) {
        congelacionDesconocida = true;
      }
    }
    // 1.32 (Oleada 2, Fase 3 — Momento 2C): la reserva
    // viva del cliente, de los espejos LOCALES (la
    // ficha pinta offline-first: nada de red aquí).
    // Tolerante: sin espejo o con espejo ilegible, la
    // ficha abre como siempre, sin aviso. La guarda de
    // vista protegida de la bandeja manda: la reserva
    // de un cliente protegido no se revela a un
    // no-dueño ni en su propia ficha.
    ReservaVista? reservaViva;
    var reservaDesconocida = false;
    if (c != null) {
      try {
        // 1.49 (A6a-01): precorte por cliente — antes se
        // decodificaban los espejos ENTEROS de reservas y
        // suplementos para resolver UNA reserva viva. Las
        // candidatas llegan por SQL y los productos solo son
        // los que esas reservas referencian (con la forma de
        // mapa de allMirror); reservaVivaDeCliente juzga con
        // su criterio exacto, así que el resultado es el mismo.
        final reservasCli =
            await LocalDb.instance.reservasDeCliente(widget.clienteId);
        final suplIds = <int>{};
        for (final r in reservasCli) {
          final sid = (r['suplemento_id'] as num?)?.toInt() ??
              int.tryParse('${r['suplemento_id'] ?? ''}');
          if (sid != null) suplIds.add(sid);
        }
        reservaViva = reservaVivaDeCliente(
          reservas: reservasCli,
          clientes: [c],
          suplementos: await LocalDb.instance
              .mirrorPorIdsCompleto('suplementos', suplIds.toList()),
          clienteId: widget.clienteId,
          ahora: ahoraUtcReal(),
          esDueno: AuthService().isOwner,
        );
      } catch (e) {
        // 20×20 T3 · S03-14: el fallo se registra y se
        // marca — antes el catch era mudo y el fallo se
        // pintaba como «no hay reserva».
        AppLog.error('ficha', 'reserva_viva_fallo', d: '$e');
        reservaDesconocida = true;
      }
    }
    // v1.3.9 (F1): el caché de accesos también se carga en
    // _enriquecerDesdeServidor (era el segundo await de red
    // sin timeout antes de pintar; misma causa del cuelgue).
    // Panel (Terra por Zen): la guarda de generación también
    // protege la carga LOCAL — sin ella, una _cargar lenta
    // (BD bloqueada) podía terminar después que una recarga
    // más nueva y repintar datos viejos — y los dos estados
    // de red se reinician aquí para que un valor de una
    // recarga anterior no sobreviva a un fallo de la nueva.
    if (!mounted || gen != _cargaGen) return;
    if (mounted) {
      final storagePrevioFicha = _c?['foto_storage'];
      setState(() {
        _cargaLocalTerminada = true;
        // 1.28 (ítem fijo): nueva foto de datos locales —
        // todas las secciones memoizadas se recrean UNA vez
        // con ella; los enriquecimientos posteriores ya no
        // pasan por aquí.
        _datosVersion++;
        _c = c;
        _reservaViva = reservaViva;
        _reservaDesconocida = reservaDesconocida;
        _enPausaCongelacion = enPausaCongelacion;
        _pagos = pagos;
        _ultimoPagoReal = ultimoReal;
        _ultimaTransferenciaPorConciliar = ultimaTransfPorConciliar;
        _suplementos = suplementos;
        _serviciosHist = serviciosHist;
        _incidencias = incidencias;
        // 1.36 FICHA (136-198): la foto vigente se
        // conserva entre recargas si el foto_storage no
        // cambió (antes cada _cargar la anulaba y la
        // credencial parpadeaba a arte/iniciales tras
        // cada cobro hasta que el fondo la reponía).
        _foto = c?['foto_storage'] == storagePrevioFicha ? _foto : null;
        // 1.29 (FB-04): foto verificada de esta foto de datos.
        _tieneFotoVerificado = tieneFotoVerificado;
        _regaloAnio = regaloAnio;
        _medicionesFicha = medicionesFicha;
        _ultimaMedicionFecha = ultimaMedicionFecha;
        _fiadoPendiente = fiadoPend;
        _especialActiva = especialActiva;
        _tieneRegistroTarifa = tieneRegistro;
        // 1.50 (A6a-17): veredictos «desconocido» de esta carga.
        _suplementosError = !suplementosOk;
        _tarifaDesconocida = tarifaDesconocida;
        _fiadoDesconocido = fiadoDesconocido;
        _congelacionDesconocida = congelacionDesconocida;
        if (_suplementosError || _fiadoDesconocido || _congelacionDesconocida) {
          AppLog.info('ficha: secciones desconocidas en la carga',
              'suplementos=$_suplementosError, '
              'fiado=$_fiadoDesconocido, '
              'congelación=$_congelacionDesconocida');
        }
        // D-13: con _pagos/_suplementos/_serviciosHist ya
        // asignados, se precalculan entradas y resumen.
        // 1.29 (FB-03): cada recarga vuelve a la muestra
        // reciente del historial.
        _historialCompleto = false;
        _entradasCache = _construirEntradas();
        // 1.25 T14: n y total son de POR VIDA (sin el
        // recorte de los últimos 10).
        // 1.49 (A6a-09): el conteo por método que alimentaba
        // metodoTop desaparece con el campo (nadie lo leía).
        _resumenPagos = (
          n: totalesVida.n,
          total: totalesVida.total,
        );
        // 1.41 (G41-FICHA): la serie del mini-gráfico de
        // regularidad (1.25 T55) se retira con él — el
        // gráfico sale ENTERO de la ficha (matiz M1 de la
        // adjudicación: no se pre-construye su traslado).
        // 1.30 FICHA-05.
        _compradoVida = compradoVida;
      });
    }
    // La ficha YA pintó con datos locales: la red enriquece
    // en segundo plano DENTRO de cada sección (el Plus y el
    // Acceso App son widgets con estado propio desde la
    // 1.28: ya no hay enriquecimiento con setState global).
    // Bloque 1: abrir directo en Editar (deslizar en Buscar).
    // Post-frame: _c ya está cargado y la ficha ya se dibujó.
    // Ronda 3-9 #1 (CRÍTICO): un protegido nunca abre el editor
    // (antes el callback post-frame lo abría aunque la ficha
    // saliera bloqueada, mostrando carnet, teléfono y sexo).
    if (widget.editarAlAbrir &&
        !_editoAlAbrir &&
        mounted &&
        c != null &&
        !esVistaProtegida(c)) {
      _editoAlAbrir = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _editar();
      });
    }
    // 1.28 (M4-B1): aterrizaje directo en la sección
    // «Acceso App» (alta de acceso desde Listas/Buscar).
    // Un protegido jamás aterriza en acciones: misma
    // guarda que editarAlAbrir.
    if (widget.irAAccesoAlAbrir &&
        !_fueAAcesso &&
        mounted &&
        c != null &&
        !esVistaProtegida(c)) {
      _fueAAcesso = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _irASeccionAcceso();
      });
    }
    // 1.50 (A6a-20): la foto de la carga corre DESACOPLADA en
    // segundo plano de verdad: _cargar ya no espera a la
    // descarga de red (FotoCache, hasta 30 s) para devolver,
    // así verificar/refrescar no quedan colgados tras pintar
    // los datos locales.
    if (c != null) {
      unawaited(_fotoCargaSegundoPlano(
          c, intencionFotoCarga, intencionFotoCargaOk));
    }
  }

  /// 1.50 (A6a-20): cuerpo de la foto de la carga, extraído de
  /// _cargarInterno para correr en segundo plano (unawaited):
  /// la guarda _fotoGen sigue descartando resultados viejos.
  Future<void> _fotoCargaSegundoPlano(Map<String, dynamic> c,
      String? intencionFotoCarga, bool intencionFotoCargaOk) async {
  // Si hay una eliminación local pendiente, el espejo aún
  // trae foto_storage hasta sincronizar: la foto NO se
  // muestra ni se descarga (etapa 4 · F2: la intención
  // pendiente manda también al pintar; corrección del
  // panel — una carga NUEVA, no solo una en vuelo, podía
  // resucitar la foto eliminada al reabrir la ficha).
  // Fix foto ficha (2026-10-29, ajuste panel Terra): la
  // pregunta de intención puede fallar si la BD está
  // bloqueada; sin red de seguridad la foto nunca se cargaba
  // (las listas no preguntan y sí la muestran). Reintento
  // acotado ante el bloqueo; si sigue fallando, decide
  // mostrarFotoFicha: mostrar salvo que en esta sesión se
  // haya borrado la foto (tombstone), para no resucitar una
  // eliminación pendiente de sincronizar (F2).
  String? intencionBd;
  var consultaFallida = false;
  // 20×20 T3 · S03-12: la generación se invalida al
  // ARRANCAR la resolución de foto de cada carga —
  // también cuando la carga nueva OCULTA la foto: antes
  // el ++ solo ocurría dentro de la rama que la muestra
  // y una descarga en vuelo de la carga anterior podía
  // resucitar la foto que la nueva ya no enseña.
  _fotoGen++;
  // 1.49 (A6a-08): si la carga ya leyó la intención con
  // éxito unos awaits atrás, esa ES la lectura (sin
  // reintento: no falló).
  if (intencionFotoCargaOk) {
    intencionBd = intencionFotoCarga;
  }
  for (var intento = 0;
      !intencionFotoCargaOk && intento < 3;
      intento++) {
    try {
      intencionBd = await LocalDb.instance
          .ultimaIntencionFoto(widget.clienteId);
      consultaFallida = false;
      break;
    } catch (_) {
      consultaFallida = true;
      if (intento < 2) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
    }
  }
  if (mostrarFotoFicha(
    intencionBd: intencionBd,
    consultaFallida: consultaFallida,
    eliminadaEnSesion:
        LocalDb.fotoEliminadaEnSesion(widget.clienteId),
  )) {
    // 1.28 (M4-A7/R1M4-B5): la rama INCREMENTA la
    // generación al arrancar. Antes la capturaba sin
    // incrementar y una descarga de una carga anterior
    // podía resucitar la foto vieja si foto_storage
    // cambiaba entre cargas.
    final gen = ++_fotoGen;
    // 1.28 (M4-A7/R2M4-H4): si el espejo ya trae la foto
    // recién puesta en este teléfono (foto_local, la
    // escribe encolarFoto), se enseña ESA sin esperar a
    // que suba y baje por sync.
    File? foto;
    final local = c['foto_local'] as String?;
    if (local != null && local.isNotEmpty) {
      final f = File(local);
      if (await f.exists()) foto = f;
    }
    foto ??= await FotoCache.instance
        .obtener(c['foto_storage'] as String?);
    // FOTO-IMPL-4: el estado de confirmación de la foto
    // vigente (proyección de fotos_cola + ops_queue).
    String? estadoFoto;
    final fotoUuid = c['foto_uuid'] as String?;
    if (fotoUuid != null && fotoUuid.isNotEmpty) {
      try {
        estadoFoto = await FotosColaService.instance
            .estadoConfirmacionFoto(fotoUuid);
      } catch (_) {}
    }
    // Si mientras descargaba se eliminó o se puso otra foto,
    // el resultado ya es viejo: no resucitarla.
    if (mounted && gen == _fotoGen) {
      setState(() {
        _estadoFoto = estadoFoto;
        if (foto != null) {
          _foto = foto;
          // 1.29 (FB-04): foto en pantalla = foto verificada.
          _tieneFotoVerificado = true;
        }
      });
    }
  }
  }

  /// Enriquecimiento de red de la ficha, SIEMPRE en segundo
  /// plano y con timeout: la ficha ya pintó con el espejo
  /// local (offline-first) y esto solo completa dos datos que
  /// viven en el servidor — el Plus residual (17/25) y el
  /// caché de accesos de la app de Clientes (F1). Antes ambos
  /// se esperaban con await dentro de _cargar, antes de
  /// pintar, y sin conexión la espera no terminaba nunca
  /// (spinner eterno con el cliente en la BD local; reporte
  /// de Jc 2026-11-02). [gen] es la generación de _cargar que
  /// lo disparó: si ya hubo otra recarga, el resultado se
  /// descarta.
  /// 1.25 T18: la carga terminó y el cliente no está en el
  /// espejo local (borrado, o a la papelera desde otro
  /// equipo). Antes esto era indistinguible de «cargando»
  /// y la ficha giraba para siempre.
  Widget _clienteNoEncontrado() {
    // 1.50 (A6a-31): desplazable — con fuente grande o
    // pantalla baja la columna (con su fila de botones)
    // desbordaba; el Center conserva el centrado normal.
    return Center(
      child: SingleChildScrollView(
        child: Padding(
        padding: const EdgeInsets.all(AppEspacio.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.person_off_rounded,
                size: 56,
                color: AppColores.textoSecundario(context)),
            const SizedBox(height: 12),
            const Text('Este cliente ya no está en este teléfono',
                textAlign: TextAlign.center,
                style: AppTexto.subtitulo),
            const SizedBox(height: 8),
            Text(
              'Pudo haberse borrado o enviado a la papelera '
              'desde otro equipo. Si acabas de sincronizar y '
              'sigue sin aparecer, ya no está en el padrón.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppColores.textoSecundario(context)),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                BotonSecundario(
                  texto: 'Volver',
                  icono: Icons.arrow_back_rounded,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: AppEspacio.sm),
                BotonPrimario(
                  texto: 'Reintentar',
                  icono: Icons.refresh_rounded,
                  onPressed: () {
                    setState(() => _cargaLocalTerminada = false);
                    _cargar();
                  },
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }

  // 1.28 (ítem fijo): _enriquecerDesdeServidor YA NO EXISTE.
  // El Plus residual y el caché de accesos se consultan
  // dentro de sus propios widgets (ficha_acceso_app.dart):
  // sus respuestas repintan solo su sección, no la ficha
  // entera.

  /// Regalo de cumpleaños del año en curso (Argón spec 2): candado anual.
  /// Retorna {'anterior': ..., 'nuevo': ...} o null si no se ha regalado.
  /// Fuentes: 1) meta local (inmediata, offline); 2) espejo de pagos con
  /// metodo='cortesia' del año actual, hora de La Habana (autoritativo
  /// tras sincronizar).
  Future<Map<String, dynamic>?> _regaloDelAnio(int clienteId,
      {Map<String, dynamic>? filaCliente}) async {
    // Argón Clientes #7: UNA sola fuente (negocio.dart), con
    // respaldo en el espejo de pagos. La copia local de aquí
    // reconstruía el «vencía el» restando 30 días fijos al
    // nuevo vencimiento: falso si el cliente estaba vencido
    // (el regalo sumó desde hoy) y con desfase de 1 día en
    // los cambios de horario de verano.
    // P-GES-86: el criterio es el ÚNICO compartido con la
    // pantalla de Cumpleaños y juzga por OCURRENCIA (la fecha
    // de celebración vigente), no por año civil. Sin fila o
    // sin nacimiento no hay ocurrencia computable: se cae a
    // la lectura legada por año, que sigue leyendo las claves
    // y cortesías de siempre.
    try {
      // 1.49 (A6a-08): quien ya trae la fila fresca del
      // cliente (la carga de la ficha) la pasa y se ahorra
      // releer el espejo solo para esta pregunta.
      final filas = filaCliente != null
          ? [filaCliente]
          : await LocalDb.instance
              .mirrorPorIds('clientes', [clienteId]);
      if (filas.isNotEmpty) {
        final ocurrencia =
            ocurrenciaCumpleVigente(filas.first, ahoraHabana());
        if (ocurrencia != null) {
          return regaloCumpleDeOcurrencia(
              clienteId, ocurrenciaIsoDe(ocurrencia));
        }
      }
    } catch (_) {}
    return regaloCumpleDelAnio(clienteId);
  }

  /// v1.2.2: historial de suplementos comprados por el cliente.
  /// La tabla usa columna data (JSON), se filtra con json_extract.
  /// 1.29 (FB-03): [sinLimite] levanta el tope de 20 ventas
  /// cuando la ficha amplía el historial a petición.
  /// 1.50 (A6a-17 · ADJ-150-11): triestado — ok=false cuando la
  /// lectura de BD falló (datos vacío SIN afirmar «sin ventas»).
  Future<({bool ok, List<Map<String, dynamic>> datos})> _suplementosDe(
      int clienteId,
      {bool sinLimite = false}) async {
    try {
      final db = await LocalDb.instance.db;
      final limite = sinLimite ? 100000 : 20;
      // Argón Clientes #6: también las ventas FIADAS a este
      // cliente (fiado_cliente_id sin cliente_id): el Estado
      // de cuenta sí las muestra y la ficha las escondía.
      // 1.49 (A6a-02): la consulta única con OR obligaba a
      // SQLite a escanear la tabla entera (el OR entre dos
      // json_extract impide usar el índice de expresión
      // idx_ventas_cliente). Ahora son DOS consultas de un
      // solo predicado —la de cliente_id sí va por el índice—
      // y la fusión reproduce el resultado de antes: mismo
      // conjunto (la rama de fiado excluye las filas ya
      // traídas por cliente_id, como el OR no duplicaba),
      // mismo orden (fecha del JSON descendente, con la
      // fecha ausente primero, como en SQLite DESC) y mismo
      // límite aplicado al conjunto ya ordenado.
      Future<List<Map<String, Object?>>> rama(
              String condicion, List<Object?> args) =>
          db.rawQuery('''
        SELECT id, data FROM ventas_suplementos
        WHERE $condicion
          AND json_extract(data, '\$.anulado') IS NULL
        ORDER BY json_extract(data, '\$.fecha') DESC
        LIMIT $limite
      ''', args);
      final rows = [
        ...await rama(
            "json_extract(data, '\$.cliente_id') = ?", [clienteId]),
        ...await rama(
            "json_extract(data, '\$.fiado_cliente_id') = ? "
            "AND (json_extract(data, '\$.cliente_id') IS NULL "
            "OR json_extract(data, '\$.cliente_id') != ?)",
            [clienteId, clienteId]),
      ];
      final lista = rows.map((r) {
        try {
          final data = jsonDecode(r['data'] as String) as Map<String, dynamic>;
          return {
            'id': r['id'],
            ...data,
          };
        } catch (e) {
          // 20×20 T5 · S03-24: una fila con el JSON
          // corrupto ya no se descarta en silencio con
          // ok:true — puede ser una venta que falta sin
          // rastro. El descarte queda en bitácora con
          // su id (el patrón de los demás descartes de
          // esta pantalla).
          AppLog.error('ficha', 'venta_suplemento_json_corrupto',
              d: 'id=${r['id']}: $e');
          return <String, dynamic>{};
        }
      }).where((m) => m.isNotEmpty).toList();
      lista.sort((a, b) {
        final fa = a['fecha'], fb = b['fecha'];
        if (fa == null && fb == null) return 0;
        if (fa == null) return -1; // SQLite DESC: NULL primero.
        if (fb == null) return 1;
        return '$fb'.compareTo('$fa');
      });
      return (ok: true, datos: lista.take(limite).toList());
    } catch (_) {
      return (ok: false, datos: <Map<String, dynamic>>[]);
    }
  }

  /// 1.29 (FB-03 · D-B1-04): amplía el historial a TODO el
  /// espejo local (pagos sin el tope de 10 y ventas sin el
  /// LIMIT 20) y reconstruye SOLO las entradas. El resumen
  /// (método preferido) y la serie del mini-gráfico NO se
  /// recomputan: salen de la muestra reciente por diseño.
  Future<void> _verHistorialCompleto() async {
    if (_historialCompleto || _cargandoHistorialCompleto) return;
    _cargandoHistorialCompleto = true;
    // 1.50 (A6a-19): generación de la carga al entrar — una
    // respuesta tardía NO pisa los datos de una recarga más
    // nueva; y el fallo se ANUNCIA (antes: try/finally sin
    // catch, fallo mudo).
    final genAlEntrar = _cargaGen;
    try {
      // 1.49 (A6a-03): sin re-escanear lo que la carga ya
      // trajo: pagos completos de la caché de la carga; las
      // ventas solo se re-piden sin límite si la muestra
      // venía recortada (20).
      final pagos = _pagosCompletosCache ??
          await pagosDe(widget.clienteId, limit: 100000);
      final suplementosTri = _suplementos.length >= 20
          ? await _suplementosDe(widget.clienteId, sinLimite: true)
          : null;
      // 1.50 (A6a-17): si la relectura falla, se conserva la
      // muestra ya pintada en vez de afirmar una lista vacía.
      final suplementos = (suplementosTri != null && !suplementosTri.ok)
          ? _suplementos
          : (suplementosTri?.datos ?? _suplementos);
      // 20×20 T3 · S03-22: con la relectura fallida el
      // historial NO queda «completo» — antes se marcaba
      // completo igual y la guarda impedía reintentarlo:
      // la muestra de 20 se afirmaba como el todo.
      final completoDeVerdad =
          suplementosTri == null || suplementosTri.ok;
      if (!mounted || genAlEntrar != _cargaGen) return;
      setState(() {
        _pagos = pagos;
        _suplementos = suplementos;
        _historialCompleto = completoDeVerdad;
        _entradasCache = _construirEntradas();
      });
    } catch (e) {
      AppLog.error('ficha historial completo', '$e');
      if (mounted && genAlEntrar == _cargaGen) {
        mostrarSnack(context,
            'No se pudo cargar el historial completo. Se sigue con la muestra reciente.',
            significado: SignificadoChip.error);
      }
    } finally {
      _cargandoHistorialCompleto = false;
    }
  }

  /// 1.30 FICHA-07: tirar hacia abajo en la ficha pide lo
  /// nuevo del servidor (pull del motor) y relee lo local.
  /// Sin conexión el pull falla en silencio y la ficha se
  /// relee igual con lo que hay en el teléfono. El botón de
  /// la nube del AppBar sigue siendo la verificación a fondo
  /// de un solo cliente (_verificarServidor); esto es el
  /// refresco ligero de todos los días.
  Future<void> _refrescarFicha() async {
    // 1.34 Campo 2 (P-7): el gesto dice la verdad y sigue
    // la regla de Jc. Fresco (≤10 min) → solo relectura
    // local, en silencio como siempre. Viejo → pull real
    // y se anuncia el desenlace (bajó / sin conexión / no
    // corrió), como en Buscar y en Admin; antes la ficha
    // bajaba SIEMPRE y callaba el resultado.
    if (await SyncEngine.instance.datosFrescos()) {
      if (!mounted) return;
      await _cargar();
      return;
    }
    SyncResultado? res;
    try {
      res = await SyncEngine.instance.pull();
    } catch (_) {
      res = null;
    }
    if (!mounted) return;
    await _cargar();
    if (!mounted) return;
    if (res == null) {
      mostrarSnack(context, 'Sin conexión. Se muestran los datos guardados en este teléfono',
          significado: SignificadoChip.alerta);
    } else if (!res.corrio) {
      mostrarSnack(context, res.resumenCorto,
          significado: SignificadoChip.alerta);
    } else if (res.error != null) {
      mostrarSnack(context, 'Sin conexión. Se muestran los datos guardados en este teléfono',
          significado: SignificadoChip.alerta);
    } else {
      mostrarSnack(context, 'Ficha actualizada',
          significado: SignificadoChip.exito);
    }
  }

  /// Verifica los datos del cliente contra el servidor (v1.0.10).
  /// Descarga la versión actual y compara con la local.
  /// v1.2.8 (E1): verifica un solo cliente vía RPC, sin pull completo.
  /// El RPC obtener_estado_cliente está en Supabase (SECURITY INVOKER).
  Future<void> _verificarServidor() async {
    if (_verificando) return;
    setState(() => _verificando = true);
    try {
      final antes = _c;
      // Llamada RPC puntual (no dispara el pipeline de sync).
      // Con timeout: sin red, «Verificando…» no puede girar
      // para siempre (misma familia que el cuelgue de _cargar).
      final res = await Supabase.instance.client
          .rpc('obtener_estado_cliente', params: {'p_id': widget.clienteId})
          .timeout(const Duration(seconds: 12));
      // 1.32 (H-RPC-6/B1-H6): la RPC devuelve null SIN
      // lanzar cuando el cliente no existe en el servidor
      // (recién inscrito sin subir, o borrado allá): es un
      // TERCER desenlace, distinto de «al día» y de error
      // de red — antes caía en el «Datos al día» y la
      // verificación daba un verde falso justo en el caso
      // que debía cazar.
      final noExisteEnServidor = res == null;
      var omitidoPorPendientes = false;
      if (res != null) {
        // Actualizar solo este cliente en el mirror local.
        final data = res is String ? jsonDecode(res) : Map<String, dynamic>.from(res as Map);
        final dataJson = jsonEncode(data['data'] ?? data);
        // Argón #7B-1: nada de insert con replace crudo (reseteaba
        // cuenta_casa a sus defaults) ni de pisar el espejo con
        // cambios locales pendientes sin sincronizar.
        final refrescado = await LocalDb.instance.refrescarMirrorCliente(
          widget.clienteId,
          dataJson,
          (data['sync_seq'] as int?) ?? 0,
        );
        if (refrescado) {
          // Actualizar FTS también.
          try {
            await LocalDb.instance.actualizarFtsCliente(widget.clienteId, dataJson, null);
          } catch (_) {}
        } else {
          omitidoPorPendientes = true;
        }
      }
      await _cargar();
      if (!mounted) return;
      // 1.50 (A6a-29): si la recarga quedó en error, NO se
      // compara ni se anuncia «Datos al día con el servidor»:
      // la ficha está en error y el verde sería falso.
      if (_errorCargaFicha) {
        mostrarSnack(context,
            'La verificación bajó los datos, pero la ficha no se pudo recargar. Revisa el aviso de error de la ficha.',
            significado: SignificadoChip.error);
        return;
      }
      final despues = _c;
      // Comparar campos clave — 1.25 T117 (F1-42): el
      // aviso nombra las ETIQUETAS de la ficha, no las
      // claves crudas de la BD («pagado_hasta, foto_storage»
      // no le dice nada a quien está en el mostrador).
      const etiquetasCampo = {
        'pagado_hasta': 'Pagado hasta',
        'estado': 'Estado',
        'telefono': 'Teléfono',
        'foto_storage': 'Foto',
        'nombre': 'Nombre',
      };
      final cambios = <String>[];
      if (antes != null && despues != null) {
        for (final k in etiquetasCampo.keys) {
          if ('${antes[k]}' != '${despues[k]}') {
            cambios.add(etiquetasCampo[k]!);
          }
        }
      }
      if (noExisteEnServidor) {
        mostrarSnack(context,
            'Este cliente aún no está en el servidor',
            significado: SignificadoChip.alerta,
            duracion: const Duration(seconds: 3));
      } else if (omitidoPorPendientes) {
        mostrarSnack(context,
            'Hay cambios locales pendientes de subir: '
            'no se tocaron los datos de este teléfono',
            significado: SignificadoChip.alerta,
            duracion: const Duration(seconds: 3));
      } else if (cambios.isEmpty) {
        mostrarSnack(context, 'Datos al día con el servidor',
            significado: SignificadoChip.exito,
            duracion: const Duration(seconds: 2));
      } else {
        mostrarSnack(context,
            'Actualizado desde el servidor: ${cambios.join(', ')}',
            significado: SignificadoChip.info,
            duracion: const Duration(seconds: 3));
      }
    } catch (e) {
      if (mounted) {
        AppLog.error('ficha', 'verificar_servidor_fallo', d: '$e');
        mostrarSnack(context, 'Error al verificar: ${mensajeErrorAmable(e, enTimeout: 'Sin respuesta del servidor; se muestran los datos de tu teléfono')}', significado: SignificadoChip.error);
      }
    } finally {
      if (mounted) setState(() => _verificando = false);
    }
  }

  /// v1.7.0: pasa el cliente a Cuenta a la Casa o se la quita
  /// (solo dueño — el menú que la invoca ya es solo del dueño).
  /// Confirma con motivo opcional, encola la op `cuenta_casa`
  /// (contrato en negocio.dart: payloadOpCuentaCasa) y refleja el
  /// cambio en el espejo local de forma optimista. El servidor
  /// revalida que el actor sea admin (blindaje de Argón).
  Future<void> _cambiarCuentaCasa(bool activar) =>
      _conGuardaFicha(() => _cambiarCuentaCasaFlujo(activar));

  Future<void> _cambiarCuentaCasaFlujo(bool activar) async {
    final c = _c;
    if (c == null || !AuthService().isOwner) return;
    final nombre = '${c['nombre'] ?? ''}';
    final motivo = await showDialog<String>(
      context: context,
      builder: (ctx) =>
          _DialogoMotivoCuentaCasa(activar: activar, nombre: nombre),
    );
    if (motivo == null || !mounted) return;
    // 1.50 (A6a-22 · ADJ-150-10): op + espejo en UNA transacción.
    final locCasa = LocalDb.instance;
    final dCasa = await locCasa.db;
    await dCasa.transaction((txn) async {
      await locCasa.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'cuenta_casa',
        payload: payloadOpCuentaCasa(
            clienteId: widget.clienteId,
            activar: activar,
            motivo: motivo),
        txn: txn,
      );
      // Reflejo optimista en el espejo (JSON + columnas dedicadas).
      await locCasa.updateMirrorCuentaCasa(
        widget.clienteId,
        activar: activar,
        motivo: motivo.isEmpty ? null : motivo,
        enIso: isoHabana(ahoraHabana()),
        por: AuthService().displayName,
        txn: txn,
      );
    });
    if (!mounted) return;
    mostrarSnack(context, activar
            ? 'Cuenta a la Casa activada'
            : 'Cuenta a la Casa retirada', significado: SignificadoChip.exito);
    SyncEngine.instance.push();
    _cargar();
  }

  /// Cliente protegido (2026-10-26): interruptor del Panel del
  /// dueño. La op la acepta solo el dueño en el servidor; aquí el
  /// panel ya es solo dueño (ver build) y el handler revalida.
  /// Reflejo optimista en el espejo para que la ficha y las listas
  /// lo muestren sin esperar el pull.
  Future<void> _cambiarProtegido(bool activar) =>
      _conGuardaFicha(() => _cambiarProtegidoFlujo(activar));

  Future<void> _cambiarProtegidoFlujo(bool activar) async {
    final c = _c;
    if (c == null || !AuthService().isOwner) return;
    final nombre = '${c['nombre'] ?? ''}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: activar
            ? 'Marcar cliente protegido'
            : 'Quitar protección',
        iconoTitulo: Icons.lock_rounded,
        contenido: Text(activar
            ? '$nombre solo mostrará foto y nombre a los '
                'entrenadores, y solo tú podrás modificarlo.'
            : '$nombre volverá a ser un cliente normal para los '
                'entrenadores.'),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(activar ? 'Proteger' : 'Quitar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 1.50 (A6a-22 · ADJ-150-10): op + espejo en UNA transacción.
    final locProt = LocalDb.instance;
    final dProt = await locProt.db;
    await dProt.transaction((txn) async {
      await locProt.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'set_cliente_protegido',
        payload: {
          'cliente_id': widget.clienteId,
          'protegido': activar ? 1 : 0,
        },
        txn: txn,
      );
      await locProt.updateMirrorProtegido(
        widget.clienteId,
        activar: activar,
        txn: txn,
      );
    });
    if (!mounted) return;
    mostrarSnack(context, activar
            ? 'Cliente protegido'
            : 'Protección retirada', significado: SignificadoChip.exito);
    SyncEngine.instance.push();
    _cargar();
  }

  /// v1.10.0 (Bloque 2, D6): texto de la fila «Tarifa especial» de
  /// Membresía. Null = no mostrar la fila.
  String? _textoTarifaEspecial(Map<String, dynamic> c) {
    // 1.50 (A6a-17): lectura fallida ≠ sin tarifa: se dice.
    if (_tarifaDesconocida) return 'No se pudo comprobar';
    final e = _especialActiva;
    if (e != null) {
      final ef = (e['monto_efectivo'] as num?)?.toDouble();
      final tr = (e['monto_transferencia'] as num?)?.toDouble();
      final partes = <String>[];
      if (ef != null) partes.add('efectivo ${fmtMonto(ef)} CUP');
      if (tr != null) {
        partes.add('transferencia ${fmtMonto(tr)} CUP');
      }
      if (partes.isEmpty) return null;
      // 1.29 (FB-06 · D-B1-06): la especial CADUCADA se marca
      // en la propia fila. El motor de cobro ya no la aplica
      // (T14-A: vencida no aplica y se cobra la tarifa
      // normal), pero la fila la enseñaba como si viviera —
      // la verdad única es: especial vencida = «VENCIDA» aquí
      // y «ya no se aplica» en la pantalla de Tarifas.
      final vencida =
          estadoRevisionTarifa(e, hoyHabanaIso()) == 'vencida';
      return '${partes.join(' · ')} (${e['periodo'] ?? 'mensual'})'
          '${vencida ? ' · VENCIDA' : ''}';
    }
    if (!_tieneRegistroTarifa) {
      final legacy = (c['tarifa_especial_transferencia'] as num?)
          ?.toDouble();
      if (legacy != null) {
        // 1.48 (F2A-03): «(legacy)» es jerga interna —
        // fuera del texto visible (016-08).
        return '${fmtMonto(legacy)} CUP por transferencia';
      }
    }
    return null;
  }

  /// 1.28 (M4-A5/R2M4-H7): los dos caminos que abren un
  /// diálogo de cobro (_pagar y _renovar) comparten guarda
  /// desde antes del primer await — dos toques apilaban dos
  /// diálogos de cobro. P-GES-34 (1.48): esa guarda ya no es
  /// la bandera propia _cobroDialogoEnCurso (retirada) sino
  /// la guardia única de la ficha (_conGuardaFicha).

  /// 1.34 (G-1, campo de Jc 2026-11-13): guarda de
  /// reentrada del flujo de foto de la ficha (bandera
  /// síncrona antes del primer await, try/finally; la foto
  /// no es acción sensible de P-GES-34 y su bandera además
  /// pinta el botón deshabilitado: se queda). Sin ella, la espera sin
  /// señal de `_tieneFoto()` —lectura de BD que tras la
  /// primera subida tarda por la contención con la cola
  /// de fotos y la sync— invitaba a tocar de nuevo el
  /// botón, y cada toque apilaba otra copia idéntica del
  /// diálogo «Foto del cliente»: las opciones «no
  /// respondían» porque cada toque solo cerraba la copia
  /// superior. Mientras la guarda vive, la cabecera pinta
  /// su botón deshabilitado con indicador (la señal de
  /// que el toque entró).
  bool _fotoDialogoEnCurso = false;

  Future<void> _pagar() => _conGuardaFicha(_pagarFlujo);

  /// 1.50 (A6a-13): preámbulo ÚNICO de los flujos de cobro de la
  /// ficha (_pagarFlujo/_renovarFlujo): cliente presente, permiso
  /// operativo de cobrar y bloqueo de Cuenta a la Casa, con
  /// chequeo de mounted tras los awaits. Devuelve el cliente o
  /// null si el flujo debe abortar.
  Future<Map<String, dynamic>?> _prepararCobroFicha() async {
    final c = _c;
    if (c == null) return null;
    // 1.24 Bloque 3: permiso operativo al tocar.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canCobrarPagos, 'cobrar pagos')) {
      return null;
    }
    if (!mounted) return null;
    // Bloque 1 (Argón AMARILLO, 2026-10-24): una Cuenta a la Casa NO
    // paga mensualidad. Antes se avisaba y se permitía cobrar igual;
    // ahora se bloquea: cobrarle un mes no cambia nada, y el botón
    // existe para que nadie lo haga por error. Si de verdad hay que
    // cobrarle, primero se quita la Cuenta a la Casa en el panel
    // del dueño.
    if (await mostrarBloqueoCasa(context, c)) return null;
    if (!mounted) return null;
    return c;
  }

  /// 1.50 (A6a-13): cierre ÚNICO de los flujos de cobro: preview +
  /// recibo con deshacer y, SOLO si el cobro no se canceló,
  /// recarga de la ficha y push. Antes ambos flujos recargaban y
  /// empujaban incluso al cancelar el preview.
  Future<void> _aplicarCobroFicha(
      Map<String, dynamic> payload, String nombreCliente) async {
    final resultadoCobro = await cobrarConPreviewYRecibo(
      context: context,
      nombreCliente: nombreCliente,
      payload: payload,
    );
    if (!mounted) return;
    if (resultadoCobro == ResultadoCobro.cancelado) return;
    if (resultadoCobro == ResultadoCobro.deshecho) {
      mostrarSnack(context, 'Cobro deshecho',
          significado: SignificadoChip.exito);
    }
    _cargar();
    SyncEngine.instance.push();
  }

  Future<void> _pagarFlujo() async {
    final c = await _prepararCobroFicha();
    if (c == null || !mounted) return;
    // 1.37 (137-26) · Yunque 1.37 (E-01): el aviso «Cliente
    // en congelación» ya NO vive aquí: está centralizado en
    // pagoDialogo (confirmarCobroEnCongelacion, en
    // dialogo_pago.dart), el embudo por el que pasa este
    // cobro y todos los demás (Listas, Dock, Directorio,
    // Papelera), con el predicado fusionado nuevo+legado.
    // Dejar el aviso local duplicaría el aviso en esta vía.
    // 1.37 (137-25): la rama «repetir» se retira — ningún
    // llamador la alcanzaba desde que «Repetir último
    // cobro» salió de la ficha (1.34); el bucle de
    // reapertura solo servía a su «Cambiar», inalcanzable
    // con permiteCambiar en falso. El flujo vivo queda en
    // una pasada, idéntico en comportamiento.
    final payload = await pagoDialogo(context, c);
    if (payload == null || !mounted) return;
    // 1.23 (Delta Argón 5ª#1): la marca 'entregado': 1 del dueño
    // ya nace dentro de pagoDialogo; no se repite aquí.
    // Bloque 1: Preview obligatorio + Recibo con Deshacer 15 s.
    // Ningún cobro se guarda sin pasar por el preview.
    await _aplicarCobroFicha(payload, '${c['nombre'] ?? ''}');
  }

  /// 1.30 (Oleada 10, FICHA-01): vender sin salir de la
  /// ficha. La hoja de abajo elige la forma de venta y el
  /// cliente viaja YA ELEGIDO: en Servicios el diálogo de
  /// venta nace con él puesto (clientePreseleccionado) y
  /// en el bote la pantalla de venta también (comprador
  /// preseleccionado). Se vende con los pomos y permisos
  /// de siempre — esto solo ahorra salir, re-buscar al
  /// cliente y el riesgo de venderle a otro por prisa.
  /// P-GES-34 (1.48): vender entra en la guardia única de
  /// acciones sensibles (antes no llevaba guarda propia).
  Future<void> _venderDesdeFicha() =>
      _conGuardaFicha(_venderDesdeFichaFlujo);

  Future<void> _venderDesdeFichaFlujo() async {
    final c = _c;
    if (c == null) return;
    // Yunque B (YB-SER-01): las CUATRO opciones de esta hoja
    // (dosis, agua y bote) exigen can_vender_suplementos en
    // el servidor. Antes solo el bote se condicionaba y las
    // dosis se ofrecían a quien no podía vender: la venta se
    // registraba en pantalla y el servidor la rebotaba.
    if (!await permisoOperativoOkConRefresco(context,
        () => PermisosEntrenador().canVenderSuplementos,
        'vender')) {
      return;
    }
    if (!mounted) return;
    final puedeBotes = AuthService().isOwner ||
        PermisosEntrenador().canVenderSuplementos;
    final eleccion = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.bolt_rounded),
              title: const Text('Dosis'),
              onTap: () => Navigator.pop(ctx, 'dosis_sin_agua'),
            ),
            ListTile(
              leading: const Icon(Icons.bolt_rounded),
              title: const Text('Dosis con agua'),
              onTap: () => Navigator.pop(ctx, 'dosis_con_agua'),
            ),
            ListTile(
              leading: const Icon(Icons.water_drop_rounded),
              title: const Text('Agua'),
              onTap: () => Navigator.pop(ctx, 'agua_suelta'),
            ),
            if (puedeBotes)
              ListTile(
                leading: const Icon(Icons.medication_rounded),
                title: const Text('Suplemento (bote)'),
                onTap: () => Navigator.pop(ctx, 'suplemento'),
              ),
          ],
        ),
      ),
    );
    if (eleccion == null || !mounted) return;
    if (eleccion == 'suplemento') {
      await _venderSuplementoDesdeFicha(c);
    } else {
      await Navigator.of(context).push(
        RutaIron(
          builder: (_) => ServiciosScreen(
            tipoInicial: eleccion,
            clientePreseleccionado: c,
          ),
        ),
      );
    }
    // La venta pudo cambiar su historial: la ficha se
    // relee al volver, como tras cobrar.
    if (mounted) _cargar();
  }

  /// FICHA-01 (bote): elegir el suplemento del catálogo
  /// local (con stock) y abrir su venta con ESTE cliente
  /// como comprador ya puesto.
  Future<void> _venderSuplementoDesdeFicha(
      Map<String, dynamic> c) async {
    final suplementos =
        await LocalDb.instance.allMirror('suplementos');
    final vendibles = suplementos
        .where((x) =>
            !LocalDb.esEliminadoDe(x) &&
            ((x['stock'] as num?)?.toInt() ?? 0) > 0)
        .toList()
      ..sort((a, b) =>
          '${a['nombre'] ?? ''}'.compareTo('${b['nombre'] ?? ''}'));
    if (!mounted) return;
    if (vendibles.isEmpty) {
      mostrarSnack(context,
          'No hay suplementos con stock para vender',
          significado: SignificadoChip.alerta);
      return;
    }
    final sel = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _DialogoElegirSuplemento(
          suplementos: vendibles),
    );
    if (sel == null || !mounted) return;
    await Navigator.of(context).push(
      RutaIron(
        builder: (_) => VentaSuplementoScreen(
          suplemento: sel,
          clienteIdInicial: (c['id'] as num?)?.toInt(),
          clienteNombreInicial: '${c['nombre'] ?? ''}',
        ),
      ),
    );
  }

  /// v1.3.3: Regala 1 mes de membresía por cumpleaños (solo dueño).
  /// Offline-first: actualiza el espejo local de forma optimista, encola
  /// la operación y muestra el diálogo de WhatsApp INMEDIATAMENTE sin
  /// esperar a la sincronización.
  /// Regala 1 mes de membresía por cumpleaños (solo dueño).
  /// Offline-first: actualiza el espejo local de forma optimista, encola
  /// la operación y muestra el diálogo de WhatsApp INMEDIATAMENTE sin
  /// esperar a la sincronización.
  ///
  /// v1.3.3 (Argón specs):
  /// - spec 2: candado anual — un regalo por año. Si ya se otorgó este
  ///   año, se va directo al reenvío del mensaje (sin regalar de nuevo).
  /// - spec 6: 1 mes = 30 días (regla del gym, igual que previewHasta
  ///   para las renovaciones normales; NO mes calendario).
  /// - spec 3: prioriza c['movil'] sobre c['telefono'] — muchos clientes
  ///   tienen el carnet (11 dígitos) en 'telefono'.
  /// 1.24 Bloque 5 (auditoría de botones #6): anti-doble-toque
  /// síncrono del regalo de cumpleaños — dos toques rápidos
  /// apilaban dos confirmaciones y podían encolar dos ops
  /// regalar_mes_cumpleanos (el candado anual se escribe tras
  /// encolar). P-GES-34 (1.48): la bandera propia
  /// _regaloEnCurso se retira; la guarda es la única de la
  /// ficha, puesta antes del primer await del flujo.
  Future<void> _regalarMes() => _conGuardaFicha(_regalarMesFlujo);

  Future<void> _regalarMesFlujo() async {
    final c = _c;
    if (c == null || !mounted) return;
    // Candado anual: si ya se regaló este año, solo reenviar el mensaje.
    if (_regaloAnio != null) {
      await _reenviarWhatsApp();
      return;
    }
    // ARGON-RESTO-B (B7): el candado se RECONSULTA en la
    // BD al entrar al flujo. _regaloAnio es la foto de
    // cuando se cargó la ficha: si el regalo se aplicó
    // entretanto desde la pantalla de Cumpleaños con
    // esta ficha abierta, la foto no lo ve y el flujo
    // aplicaría el regalo DOS veces. Cumpleaños ya
    // re-chequeaba antes de aplicar; la ficha, no.
    _regaloAnio = await _regaloDelAnio(widget.clienteId);
    if (!mounted) return;
    if (_regaloAnio != null) {
      await _reenviarWhatsApp();
      return;
    }
    final nombre = '${c['nombre'] ?? ''}';
    final pagadoHastaActual = c['pagado_hasta'] as String?;
    // Calcula el nuevo vencimiento localmente (30 días desde lo vigente).
    final nuevoHasta = previewHastaDias(pagadoHastaActual, 30);
    final hastaFmt = fmtFecha(nuevoHasta);
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('🎁 Regalar mensualidad'),
        // 1.44 (regalo con resumen): la confirmación enseña
        // el resumen COMPLETO — quién, qué y el vencimiento
        // actual → nuevo. La versión anterior solo decía la
        // fecha nueva: Jc regaló un mes sin querer probando
        // la app (2026-12-03) porque nada le enseñó el
        // efecto antes de subir.
        content: Text('A $nombre le regalas 1 mes gratis por '
            'su cumpleaños (30 días).\n\n'
            'Su vencimiento pasa del '
            '${pagadoHastaActual != null ? fmtFecha(pagadoHastaActual) : 'sin vencimiento vigente'} '
            'al $hastaFmt.'),
        actions: [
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
    if (confirmar != true || !mounted) return;
    // P-GES-86: re-chequeo triestado del candado por
    // ocurrencia ANTES de aplicar (la foto _regaloAnio pudo
    // quedar vieja con la ficha abierta): null = no se pudo
    // comprobar → no se aplica; true = ya regalado → reenvío.
    final ocurrencia = ocurrenciaCumpleVigente(c, ahoraHabana());
    final ocurrenciaIso =
        ocurrencia != null ? ocurrenciaIsoDe(ocurrencia) : null;
    if (ocurrenciaIso != null) {
      final aplicado =
          await regaloCumpleOcurrenciaAplicado(widget.clienteId, ocurrenciaIso);
      if (!mounted) return;
      if (aplicado == null) {
        mostrarSnack(context,
            'No se pudo comprobar el regalo de este cumpleaños. No se aplicó nada; inténtalo de nuevo.',
            significado: SignificadoChip.error);
        return;
      }
      if (aplicado) {
        _regaloAnio = await _regaloDelAnio(widget.clienteId);
        if (!mounted) return;
        await _reenviarWhatsApp();
        return;
      }
    }
    // P-GES-86: aplicación ATÓMICA — espejo, op, procedencia
    // y candado por ocurrencia en UNA transacción local, con
    // relectura del candado y del vencimiento DENTRO de ella
    // (antes eran awaits sueltos: un corte a mitad dejaba el
    // regalo a medias y el nuevo «hasta» salía de una foto
    // vieja). Mismo patrón que la pantalla de Cumpleaños.
    final opUuidRegalo = const Uuid().v4();
    final claveCandado = ocurrenciaIso != null
        ? claveRegaloCumpleOcurrencia(widget.clienteId, ocurrenciaIso)
        : 'regalo_cumple_${widget.clienteId}_${ahoraHabana().year}';
    var aplicadoEnTxn = false;
    String? hastaPrevioTxn;
    var nuevoHastaFinal = nuevoHasta;
    try {
      final d = await LocalDb.instance.db;
      await d.transaction((txn) async {
        final clavesCandado = <String>[
          claveCandado,
          if (ocurrenciaIso != null)
            for (final a in aniosLegadosRegaloCumple(ocurrenciaIso))
              'regalo_cumple_${widget.clienteId}_$a',
        ];
        for (final k in clavesCandado) {
          if (await LocalDb.instance.getMeta(k, txn: txn) != null) {
            aplicadoEnTxn = true;
            return;
          }
        }
        final filasCli = await txn.query('clientes',
            where: 'id=?', whereArgs: [widget.clienteId], limit: 1);
        if (filasCli.isNotEmpty) {
          try {
            final data = jsonDecode('${filasCli.first['data']}')
                as Map<String, dynamic>;
            hastaPrevioTxn = data['pagado_hasta'] as String?;
          } catch (_) {}
        }
        nuevoHastaFinal = previewHastaDias(hastaPrevioTxn, 30);
        // a) Actualización optimista en el espejo local.
        await LocalDb.instance.updateMirrorPagadoHasta(
            widget.clienteId, nuevoHastaFinal,
            txn: txn);
        // b) Encolar la operación para el servidor.
        // v1.3.3 (Argón): incluir 'fecha' para que el servidor use el día del
        // regalo, no el día de la sincronización (desfase si se regala offline).
        await LocalDb.instance.queueOp(
          opUuid: opUuidRegalo,
          tipo: 'regalar_mes_cumpleanos',
          payload: {
            'cliente_id': widget.clienteId,
            'fecha': isoHabana(ahoraHabana()).substring(0, 10),
          },
          txn: txn,
        );
        // b1) YS-5 (H5 de la revisión de Argón): el regalo sella
        // SU op como autora del vencimiento que acaba de pintar
        // (ver el mismo paso en cumpleanos.dart).
        await LocalDb.instance.registrarProcedenciaPago(
            widget.clienteId, opUuidRegalo,
            txn: txn);
        // b2) Candado local: por OCURRENCIA (P-GES-86).
        await LocalDb.instance.setMeta(
            claveCandado,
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
      _regaloAnio = await _regaloDelAnio(widget.clienteId);
      if (!mounted) return;
      await _reenviarWhatsApp();
      return;
    }
    // c) Disparar sincronización sin esperar.
    unawaited(SyncEngine.instance.push());
    if (!mounted) return;
    _cargar();
    // d) Mostrar INMEDIATAMENTE el diálogo de WhatsApp, con
    // el vencimiento que la transacción dejó de verdad.
    final anteriorFinal = hastaPrevioTxn ?? pagadoHastaActual;
    await _mostrarDialogoWhatsApp(
      nombre: nombre,
      hastaFmt: _fmtFechaLarga(nuevoHastaFinal),
      anteriorFmt: (anteriorFinal != null && anteriorFinal.length >= 10)
          ? _fmtFechaLarga(anteriorFinal)
          : null,
    );
  }

  /// 1.36: Mes de cortesía (solo dueño) — el regalo
  /// discrecional de Jc, SIN candado anual (ese es solo del
  /// regalo de cumpleaños de arriba). La mecánica es la misma
  /// de aquel: fecha calculada con previewHastaDias
  /// (max(vigencia, hoy) + 30 días, la regla del servidor),
  /// reflejo optimista en el espejo, op encolada con la fecha
  /// de negocio y sello de procedencia. Cambia el contrato:
  /// la op es `regalar_mes` (servidor en vivo desde el
  /// 2026-11-18) y NO hay diálogo de WhatsApp — no es una
  /// felicitación, es un acto del mostrador; la ficha
  /// recargada enseña el resultado.
  /// Anti-doble-toque síncrono, como el del cumpleaños (dos
  /// cortesías apiladas por un doble toque serían dos meses
  /// reales). P-GES-34 (1.48): la bandera propia
  /// _cortesiaEnCurso se retira; la guarda es la única.
  Future<void> _regalarMesCortesia() =>
      _conGuardaFicha(_regalarMesCortesiaFlujo);

  Future<void> _regalarMesCortesiaFlujo() async {
    final c = _c;
    if (c == null || !mounted || !AuthService().isOwner) return;
    // Yunque 1.36 (C3-02): la fila se oculta para la Casa y
    // los eliminados; el flujo repite la guarda en profundidad
    // por si una superficie vieja lo invocara (el servidor
    // también los rechaza).
    if (LocalDb.cuentaCasaDe(c) || LocalDb.esEliminadoDe(c)) {
      return;
    }
    final nombre = '${c['nombre'] ?? ''}';
    final pagadoHastaActual = c['pagado_hasta'] as String?;
    // La confirmación enseña la fecha RESULTANTE antes de
    // confirmar, calculada con la regla del servidor.
    final nuevoHasta = previewHastaDias(pagadoHastaActual, 30);
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Mes de cortesía',
        iconoTitulo: Icons.card_giftcard_rounded,
        // 1.44 (regalo con resumen): también la cortesía
        // enseña actual → nuevo antes de confirmar.
        contenido: Text('A $nombre le das 1 mes gratis de '
            'cortesía (30 días).\n\n'
            'Su vencimiento pasa del '
            '${pagadoHastaActual != null ? _fmtFechaLarga(pagadoHastaActual) : 'sin vencimiento vigente'} '
            'al ${_fmtFechaLarga(nuevoHasta)}.'),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Dar el mes'),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;
    // 1.50 (A6a-16): aplicación ATÓMICA, como el regalo de
    // cumpleaños (P-GES-86): espejo, op y procedencia en UNA
    // transacción local, releyendo pagado_hasta DENTRO de ella
    // (antes eran 3 awaits sueltos desde la foto previa al
    // diálogo: un corte a mitad concedía el mes a medias y el
    // snack afirmaba una fecha no confirmada).
    final opUuidCortesia = const Uuid().v4();
    var nuevoHastaFinal = nuevoHasta;
    try {
      final d = await LocalDb.instance.db;
      await d.transaction((txn) async {
        final filasCli = await txn.query('clientes',
            where: 'id=?', whereArgs: [widget.clienteId], limit: 1);
        if (filasCli.isNotEmpty) {
          try {
            final data = jsonDecode('${filasCli.first['data']}')
                as Map<String, dynamic>;
            nuevoHastaFinal =
                previewHastaDias(data['pagado_hasta'] as String?, 30);
          } catch (_) {}
        }
        // a) Reflejo optimista en el espejo local: la ficha
        // enseña el nuevo vencimiento en el acto.
        await LocalDb.instance.updateMirrorPagadoHasta(
            widget.clienteId, nuevoHastaFinal,
            txn: txn);
        // b) Encolar la op del contrato (payload {cliente_id,
        // fecha}: la fecha de negocio, no la del día del push).
        await LocalDb.instance.queueOp(
          opUuid: opUuidCortesia,
          tipo: 'regalar_mes',
          payload: {
            'cliente_id': widget.clienteId,
            'fecha': isoHabana(ahoraHabana()).substring(0, 10),
          },
          txn: txn,
        );
        // b1) Sello de procedencia, como en el regalo de
        // cumpleaños: esta op es la autora del vencimiento
        // recién pintado.
        await LocalDb.instance.registrarProcedenciaPago(
            widget.clienteId, opUuidCortesia,
            txn: txn);
      });
    } catch (_) {
      if (mounted) {
        mostrarSnack(context,
            'No se pudo dar el mes de cortesía. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    mostrarSnack(context,
        'Mes de cortesía dado: pagado hasta el ${fmtFecha(nuevoHastaFinal)}',
        significado: SignificadoChip.exito);
    // c) Disparar sincronización sin esperar.
    unawaited(SyncEngine.instance.push());
    _cargar();
  }

  /// Reenvía el mensaje de WhatsApp del regalo ya otorgado este año
  /// (Argón spec 2): no aplica otro mes, solo reabre el diálogo.
  Future<void> _reenviarWhatsApp() async {
    final c = _c;
    if (c == null || !mounted) return;
    final r = _regaloAnio;
    String? anterior = r?['anterior'] as String?;
    var nuevo = r?['nuevo'] as String?;
    nuevo ??= c['pagado_hasta'] as String?;
    if (nuevo == null || nuevo.length < 10) {
      mostrarSnack(context, 'No hay datos del regalo para reenviar', significado: SignificadoChip.alerta);
      return;
    }
    await _mostrarDialogoWhatsApp(
      nombre: '${c['nombre'] ?? ''}',
      hastaFmt: _fmtFechaLarga(nuevo),
      anteriorFmt:
          (anterior != null && anterior.length >= 10) ? _fmtFechaLarga(anterior) : null,
    );
  }

  /// Diálogo de WhatsApp para el regalo (nuevo o reenvío).
  /// Argón spec 4: incluye campo de teléfono editable; si no hay número
  /// válido, permite escribirlo, guardarlo en la ficha y abrir WhatsApp.
  Future<void> _mostrarDialogoWhatsApp({
    required String nombre,
    required String hastaFmt,
    required String? anteriorFmt,
  }) async {
    // 1.25 T17: el teléfono efectivo único.
    final telefono = _telefonoEfectivoWa(_c);
    // Ronda 3-9 #4: el campo guarda 8 dígitos (como el resto de
    // la app) y el '+53 ' va solo como prefijo visual. Antes se
    // inicializaba con los 10 dígitos wa.me (53…) y el prefijo
    // '+' duplicaba la idea del código de país.
    final telefonoInicial =
        telefono.length == 10 ? telefono.substring(2) : telefono;
    final mensaje = _mensajeRegalo(
        nombre: nombre, hastaFmt: hastaFmt, anteriorFmt: anteriorFmt);
    if (!mounted) return;
    // ARGON-RESTO-B (B7): el diálogo devuelve la ELECCIÓN
    // y el compartir se espera AQUÍ, dentro del flujo del
    // regalo: la guardia única sigue puesta
    // durante todo el compartir. Antes el botón cerraba
    // el diálogo primero y compartía después: el await
    // del showDialog se resolvía al cerrar, el flujo
    // terminaba y la bandera caía mientras la tarjeta
    // aún leía la BD y precargaba la foto.
    final eleccion = await showDialog<String>(
      context: context,
      builder: (ctx) => _DialogoWhatsAppRegalo(
        mensaje: mensaje,
        telefonoInicial: telefonoInicial,
        alCopiar: () => mostrarSnack(context, 'Mensaje copiado'),
        alAbrir: (telCrudo) => _abrirWhatsAppRegalo(telCrudo, mensaje),
        // S03-88: las salidas tarjeta/copiado también
        // guardan el teléfono corregido del campo.
        alGuardarTelefono: (telCrudo) async {
          await _guardarTelefonoRegalo(telCrudo);
        },
        // CAMPO-G17: la felicitación también puede salir con
        // su tarjeta póster (imagen + este mismo texto).
        conTarjeta: true,
      ),
    );
    if (eleccion == 'tarjeta' && mounted) {
      await _compartirTarjetaRegalo(
        nombre: nombre,
        hastaFmt: hastaFmt,
        anteriorFmt: anteriorFmt,
        mensaje: mensaje,
      );
    }
  }

  /// Guarda en la ficha el teléfono tecleado en el diálogo
  /// del regalo si cambió y hay permiso. Devuelve el
  /// teléfono normalizado (10 dígitos wa.me) o '' si no
  /// es válido.
  /// 20×20 T3 · S03-88: la persistencia vive fuera de
  /// «Abrir WhatsApp» — las salidas «tarjeta» y «copiado»
  /// también la consumen, y el teléfono corregido en el
  /// campo ya no se descarta al salir por ellas.
  Future<String> _guardarTelefonoRegalo(String telCrudo) async {
    final c = _c;
    final tel = _normalizarTelefono(telCrudo);
    if (tel.isEmpty) return '';
    // Guardar el teléfono en la ficha si cambió (Argón spec 4).
    // Veredicto de Argón: guardar SIEMPRE los 8 dígitos (sin el
    // 53), porque validarTelefono() en el resto de la app exige
    // d.length == 8; 10 dígitos romperían el formulario normal.
    final actual = _normalizarTelefono('${c?['telefono'] ?? ''}');
    // 1.24 Bloque 3: persistir el teléfono nuevo es un
    // editar_cliente (can_editar_fichas en el servidor).
    // Sin la clave, el número tecleado se usa solo para
    // abrir ESTE chat: no se toca el espejo ni se encola
    // una op que rebotaría dejando el espejo divergente.
    if (tel != actual && PermisosEntrenador().canEditarFichas) {
      final tel8 = tel.length == 10 ? tel.substring(2) : tel;
      // 1.25 Panel 9: el teléfono anterior viaja en
      // la op (registro antes → después).
      final payloadTel = <String, dynamic>{
        'cliente_id': widget.clienteId,
        'telefono': tel8,
      };
      final antesTel = antesEdicionCliente(
          {'telefono': '${c?['telefono'] ?? ''}'}, payloadTel);
      if (antesTel.isNotEmpty) payloadTel['antes'] = antesTel;
      // 1.50 (A6a-26): espejo + op en UNA transacción y con
      // captura: si encolar falla, el espejo NO afirma un
      // teléfono que el servidor nunca recibirá, y el fallo
      // se anuncia en vez de escapar mudo.
      try {
        final locTel = LocalDb.instance;
        final dTel = await locTel.db;
        await dTel.transaction((txn) async {
          await locTel
              .updateMirrorTelefono(widget.clienteId, tel8, txn: txn);
          await locTel.queueOp(
            opUuid: const Uuid().v4(),
            tipo: 'editar_cliente',
            payload: payloadTel,
            txn: txn,
          );
        });
      } catch (e) {
        AppLog.error('ficha guardar teléfono regalo', '$e');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo guardar el teléfono. Se abre el chat sin guardarlo.',
              significado: SignificadoChip.error);
        }
      }
      unawaited(SyncEngine.instance.push());
    }
    return tel;
  }

  /// Abre WhatsApp con el mensaje del regalo al número
  /// tecleado en el diálogo (guardándolo antes si
  /// cambió, vía [_guardarTelefonoRegalo]). Devuelve
  /// false si el número no es válido (el diálogo enseña
  /// el aviso y se queda abierto); true si abrió.
  Future<bool> _abrirWhatsAppRegalo(
      String telCrudo, String mensaje) async {
    final tel = await _guardarTelefonoRegalo(telCrudo);
    if (tel.isEmpty) return false;
    final url =
        Uri.parse('https://wa.me/$tel?text=${Uri.encodeComponent(mensaje)}');
    // 1.36 H-B1 (136-320): si WhatsApp no abre, no se
    // finge el envío.
    // 1.50 (A6a-26): la excepción de launchUrl vale como false.
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      AppLog.error('ficha abrir WhatsApp regalo', '$e');
      ok = false;
    }
    if (!ok) {
      if (mounted) {
        mostrarSnack(context, 'No se pudo abrir WhatsApp.',
            significado: SignificadoChip.alerta);
      }
      return false;
    }
    return true;
  }

  /// CAMPO-G17 (reporte de Jc, 2026-11-21): la vía con
  /// tarjeta del diálogo del regalo — delega en el helper
  /// compartido [compartirTarjetaRegaloCumple] (la pantalla
  /// de Cumpleaños lo usa con SU mensaje canónico). Aquí la
  /// foto que ya vive en pantalla (_foto) y la fila de la
  /// ficha mandan en la resolución.
  Future<void> _compartirTarjetaRegalo({
    required String nombre,
    required String hastaFmt,
    required String? anteriorFmt,
    required String mensaje,
  }) async {
    if (!mounted) return;
    await compartirTarjetaRegaloCumple(
      context,
      clienteId: widget.clienteId,
      fila: _c,
      fotoEnPantalla: _foto,
      nombre: nombre,
      hastaFmt: hastaFmt,
      anteriorFmt: anteriorFmt,
      mensaje: mensaje,
    );
  }

  /// Mensaje de felicitación con formato WhatsApp (Argón spec 5):
  /// fechas anterior/nueva, saltos de línea y *negritas*.
  String _mensajeRegalo({
    required String nombre,
    required String hastaFmt,
    required String? anteriorFmt,
  }) {
    final b = StringBuffer();
    b.writeln('📩 Mensaje enviado por el sistema de gestión de Iron Body Gym:');
    b.writeln('¡Feliz cumpleaños, *$nombre*! 🎂🎉');
    b.writeln('Te hemos regalado 1 mensualidad por tu día.');
    if (anteriorFmt != null) {
      b.writeln('📅 Vencía el: *$anteriorFmt*');
      b.writeln('✅ Nuevo vencimiento: *$hastaFmt*');
      b.writeln('¡A seguir dándole duro! — Iron Body Gym 💪🔥');
    } else {
      b.writeln('✅ Válida hasta el: *$hastaFmt*');
      b.writeln('¡Te esperamos para entrenar! — Iron Body Gym 💪🔥');
    }
    // Jc 2026-11-01: toda notificación automática indica que la
    // respuesta va a su número (este mensaje no lleva la línea
    // automática común porque ya abre con el aviso del sistema).
    b.writeln('📲 _Si vas a responder, escríbenos al 58191577._');
    return b.toString();
  }

  /// "2026-12-05" → "5 de diciembre".
  String _fmtFechaLarga(String? iso) {
    // 1.28 (M4-A3): parser estricto — antes p[1]/p[2] tras un
    // split('-') lanzaban RangeError con una fecha legada
    // mal formada ('2026/11/05') en pleno build.
    final d = fechaIsoEstricta(iso);
    if (d == null) return '—';
    const meses = [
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
    return '${d.day} de ${meses[d.month]}';
  }

  /// Normaliza un teléfono cubano para wa.me (Argón spec 3).
  /// Implementación en negocio.dart (probada).
  String _normalizarTelefono(String tel) => normalizarTelefonoWaMe(tel);

  /// 1.25 T17: EL teléfono efectivo del cliente, calculado
  /// de una sola manera: el primer número válido entre
  /// movil y telefono, en forma wa.me (53 + 8 dígitos) o ''
  /// si no hay ninguno. En clientes migrados el celular
  /// vive en movil y telefono puede traer el carnet u otro
  /// dato. Lo usan la fila visible de la ficha, WhatsApp,
  /// el regalo y el reenvío del recibo: lo que se ve es lo
  /// que se abre (antes cada camino derivaba el suyo y la
  /// fila podía enseñar un número que no era el móvil).
  /// 1.29 (Oleada 3, FB-01): la regla vive ahora en la capa
  /// de datos (negocio.dart: telefonoEfectivoWa) y la
  /// comparten Buscar y Listas; este método queda como
  /// envoltorio con la firma histórica de la ficha.
  String _telefonoEfectivoWa(Map<String, dynamic>? c) =>
      telefonoEfectivoWa(c ?? const {});

  /// El teléfono efectivo en forma local (8 dígitos) para
  /// enseñarlo en la ficha; '—' si no hay ninguno válido.
  /// 1.29 (FB-01): delega en telefonoEfectivoLocal.
  String _telefonoEfectivoVisible(Map<String, dynamic>? c) =>
      telefonoEfectivoLocal(c ?? const {});

  // E3-F (F-A): el resumen de la antigua «Información
  // personal» plegada se retira con su tarjeta — el bloque
  // de información va DESPLEGADO y ya no hay puerta que
  // resumir.

  // 1.50 (A6a-18): editar entra en la guardia única de la
  // ficha (P-GES-34), como el resto de acciones sensibles:
  // el doble toque ya no apila dos diálogos de edición.
  Future<void> _editar() => _conGuardaFicha(_editarFlujo);

  Future<void> _editarFlujo() async {
    final c = _c;
    if (c == null) return;
    // 1.24 Bloque 3: editar la ficha cuelga de can_editar_fichas.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canEditarFichas, 'editar fichas')) {
      return;
    }
    // Ronda 3-9 #1 (CRÍTICO, defensa en profundidad): aunque se
    // invoque directo, un protegido no se edita.
    if (esVistaProtegida(c)) return;
    // 1.30 FICHA-10: el diálogo enseña y edita el teléfono
    // EFECTIVO (móvil primero), el mismo que la ficha muestra
    // y WhatsApp abre — antes enseñaba la columna `telefono`,
    // que en un cliente migrado puede traer otro dato (el
    // carnet, un número viejo) y editarlo no cambiaba el
    // número que de verdad se usa.
    final telEfectivoVisible = _telefonoEfectivoVisible(c);
    final telEfectivoOrig =
        telEfectivoVisible == '—' ? null : telEfectivoVisible;
    final datos = await showDialog<_DatosEditarCliente>(
      context: context,
      builder: (ctx) => _DialogoEditarCliente(
        nombreInicial: '${c['nombre'] ?? ''}',
        telefonoInicial: telEfectivoOrig ?? '',
        carnetInicial: '${c['carnet'] ?? ''}',
        sexoInicial: '${c['sexo'] ?? 'M'}',
        alElegirDeContactos: _elegirDeContactos,
      ),
    );
    if (datos == null || !mounted) return;
    final sexo = datos.sexo;
    // 1.28 (M4-A17/R3M4-H8): el teléfono se limpia a DÍGITOS
    // antes de validar y guardar. El formatter digitsOnly
    // solo corre al TECLEAR: el valor inicial legado o el de
    // un contacto elegido entraban con espacios («5812
    // 3456»), pasaban la validación (que limpia) y se
    // GUARDABAN sucios. La comparación de cambios también
    // usa el valor limpio.
    // Yunque 1.34 (C5-3): la limpieza pasa por
    // sanitizarTelefono (la vía de Inscribir y del diálogo de
    // teléfono): acepta el prefijo internacional 53 y guarda
    // los 8 dígitos limpios. Esta vía solo quitaba no-dígitos
    // y RECHAZABA «5358191577», que las demás vías aceptan.
    final telCrudo = datos.telefono.trim();
    final tel =
        // P-GES-35: un solo punto de normalización (telefonoCanonico).
        telCrudo.isEmpty ? '' : (telefonoCanonico(telCrudo) ?? '');
    final car = datos.carnet.trim();
    if (telCrudo.isNotEmpty && tel.isEmpty) {
      mostrarSnack(context, 'Teléfono inválido: 8 dígitos empezando con 5 o 6', significado: SignificadoChip.alerta);
      return;
    }
    // 1.37.1 (rectificación de Jc 2026-11-20): la edición
    // NO juzga el formato del carnet — ni intacto ni
    // cambiado: cualquier longitud guarda igual y la
    // unicidad la guarda el servidor (la guarda E-03 de
    // la 1.37 desaparece; ver validarCarnet).
    if (datos.nombre.trim().isEmpty) {
      mostrarSnack(context, 'El nombre no puede estar vacío', significado: SignificadoChip.alerta);
      return;
    }
    // Argón B7: enviar SIEMPRE todos los campos básicos (como v1.2.9)
    // para no depender de que el backend maneje payload parcial.
    // NUNCA viajan campos sensibles por aquí (ajuste 4): ni
    // pagado_hasta (va por _editarSensible, solo dueño), ni tarifa
    // especial (va por el modal D6), ni Casa/permisos/accesos.
    final orig = _c ?? {};
    final nuevoNombre = datos.nombre.trim();
    final nuevoTel = tel.isEmpty ? null : tel;
    final nuevoCar = car.isEmpty ? null : car;
    // 20×20 T3 · S03-28: VACIAR un teléfono/carnet que
    // tenía valor NO se convierte en un null fingido:
    // payloadBasico omite las claves null (el servidor
    // nunca recibe el borrado) y el espejo lo perdía
    // hasta la siguiente bajada, que lo resucitaba. El
    // vaciado queda sin efecto CLARO: se conserva el
    // valor y se avisa al guardar (el borrado real de
    // estos campos no cabe en el contrato de
    // editar_cliente de hoy).
    final telVaciado = tel.isEmpty && telEfectivoOrig != null;
    final carVaciado = car.isEmpty &&
        ((orig['carnet'] as String?)?.isNotEmpty ?? false);
    final telFinal = telVaciado ? telEfectivoOrig : nuevoTel;
    final carFinal =
        carVaciado ? (orig['carnet'] as String?) : nuevoCar;
    // Si no cambió nada, no encolar. 1.30 FICHA-10: el teléfono
    // se compara contra el EFECTIVO original, no contra la
    // columna `telefono` (ver la nota al abrir el diálogo).
    final huboCambios = nuevoNombre != '${orig['nombre'] ?? ''}' ||
        telFinal != telEfectivoOrig ||
        carFinal != (orig['carnet'] as String?) ||
        sexo != orig['sexo'];
    if (!huboCambios) {
      if (!mounted) return;
      mostrarSnack(context, 'Sin cambios');
      return;
    }
    // Argón #7B-3: sin duplicados de carnet ni teléfono de otro
    // cliente. El carnet bloquea con el valor completo de 6
    // u 11 dígitos idéntico al de otro (Yunque 1.37 E-02; la
    // regla vieja de solo-11 quedó derogada por el contrato
    // único: compartir solo la fecha con un valor completo
    // distinto —6 contra 11— no es duplicado). El teléfono
    // siempre bloquea. posiblesDuplicados mira solo activos,
    // igual que en inscribir.
    if (telFinal != telEfectivoOrig ||
        carFinal != (orig['carnet'] as String?)) {
      final dups = await posiblesDuplicados(
        nombre: nuevoNombre,
        telefono: telFinal,
        carnet: carFinal,
      );
      final carnetDigitos =
          (carFinal ?? '').replaceAll(RegExp(r'[^0-9]'), '');
      final telDigitos =
          (telFinal ?? '').replaceAll(RegExp(r'[^0-9]'), '');
      // Panel Luna sobre #7B-3: el bloqueo se decide por los datos
      // crudos (motivoBloqueoEdicion), no por el motivo único de
      // posiblesDuplicados, que prioriza carnet y enmascaraba el
      // teléfono cuando ambos coincidían.
      final bloqueos = dups
          .map((d) => MapEntry(d,
              motivoBloqueoEdicion(d, widget.clienteId, carnetDigitos, telDigitos)))
          .where((e) => e.value != null)
          .toList();
      if (bloqueos.isNotEmpty && mounted) {
        final c0 = bloqueos.first.key;
        final mot = bloqueos.first.value!;
        mostrarSnack(context, 'El $mot ya pertenece a "${c0['nombre']}"', significado: SignificadoChip.alerta);
        return;
      }
    }
    // G#5 (Hy4): si el teléfono efectivo de este cliente
    // vive en `movil` (migrados: el lector efectivo mira
    // `movil` primero y `telefono` puede traer el carnet
    // u otro dato), la edición escribe TAMBIÉN `movil` —
    // en la op y en el espejo — o el número que la app
    // usa de verdad no cambia aunque el diálogo confirme.
    final movilEfectivoWa =
        normalizarTelefonoWaMe('${orig['movil'] ?? ''}');
    final editaMovil = telFinal != null &&
        movilEfectivoWa.isNotEmpty &&
        telefonoEfectivoWa(orig) == movilEfectivoWa;
    final payload = payloadBasico(
      clienteId: widget.clienteId,
      nombre: nuevoNombre,
      telefono: telFinal,
      movil: editaMovil ? telFinal : null,
      carnet: carFinal,
      sexo: sexo,
    );
    // 1.25 Panel 9: foto «antes» de los campos que cambian,
    // para el registro antes → después de la Auditoría.
    final antesBasico = antesEdicionCliente(orig, payload);
    if (antesBasico.isNotEmpty) payload['antes'] = antesBasico;
    // 1.50 (A6a-22 · ADJ-150-10): op + parche optimista en UNA
    // transacción (el parche va DESPUÉS de encolar dentro de
    // ella: si algo falla, nada queda a medias).
    final locEd = LocalDb.instance;
    final dEd = await locEd.db;
    await dEd.transaction((txn) async {
      await locEd.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'editar_cliente',
        payload: payload,
        txn: txn,
      );
      await locEd.updateMirrorBasico(widget.clienteId, {
        'nombre': nuevoNombre,
        'telefono': telFinal,
        // G#5 (Hy4): el espejo también: si el efectivo vive
        // en `movil`, ahí es donde el lector lo seguirá
        // buscando tras la edición.
        if (editaMovil) 'movil': telFinal,
        'carnet': carFinal,
        'sexo': sexo,
      }, txn: txn);
    });
    // 1.30 O7 (clase B): los controladores viven y mueren en
    // el State de _DialogoEditarCliente; aquí ya no hay nada
    // que disponer (la regresión 2 de la v1.3.1 queda cerrada
    // por construcción).
    if (!mounted) return;
    mostrarSnack(context, 'Cambios guardados', significado: SignificadoChip.exito);
    _cargar();
    SyncEngine.instance.push();
    // S03-28: si se intentó vaciar teléfono o carnet,
    // el aviso de que ese vaciado no se aplicó va en
    // diálogo, no en silencio.
    if ((telVaciado || carVaciado) && mounted) {
      await DialogoApp.confirmar(context,
          titulo: 'Un campo no se vació',
          mensaje: 'Vaciar '
              '${telVaciado && carVaciado ? 'el teléfono y el carnet' : telVaciado ? 'el teléfono' : 'el carnet'} '
              'no se puede guardar desde la edición: el '
              'valor anterior se mantiene. El resto de los '
              'cambios sí se guardó.',
          aceptar: 'Entendido',
          cancelar: null);
    }
  }

  /// v1.10.0 (Bloque 2, Argón ajuste 4): datos SENSIBLES, solo dueño.
  /// Hoy el único escalar sensible editable aquí es pagado_hasta
  /// (solo lo fija el dueño, regla de MODO ESTRICTO). Casa, permisos
  /// y accesos tienen sus flujos dedicados y NO se duplican en este
  /// modal: desde aquí se enlaza a ellos. Encola la op NUEVA
  /// update_cliente_sensible (el servidor deberá validarla después).
  // 1.50 (A6a-18): también bajo la guardia única (toca
  // pagado_hasta: un doble toque duplicaría la op sensible).
  Future<void> _editarSensible() =>
      _conGuardaFicha(_editarSensibleFlujo);

  Future<void> _editarSensibleFlujo() async {
    final c = _c;
    if (c == null || !AuthService().isOwner) return;
    DateTime? pagadoHasta;
    final phRaw = c['pagado_hasta'] as String?;
    if (phRaw != null && phRaw.isNotEmpty) {
      pagadoHasta = DateTime.tryParse(phRaw);
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => DialogoApp(
          titulo: 'Datos sensibles',
          iconoTitulo: Icons.security_rounded,
          contenido: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Solo el dueño cambia estos datos. La Cuenta a la '
                'Casa, los permisos y los accesos tienen sus propios '
                'controles en el Panel del dueño.',
                style: AppTexto.secundario,
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  // Argón #7B-5: initialDate fuera de [first, last]
                  // rompe el diálogo; hoy en hora Habana y límites
                  // con holgura.
                  final hoyHab = ahoraHabana();
                  final minDate = DateTime(2020);
                  final maxDate = DateTime(hoyHab.year + 10, 12, 31);
                  var initDate = pagadoHasta ??
                      DateTime(hoyHab.year, hoyHab.month, hoyHab.day);
                  if (initDate.isBefore(minDate)) initDate = minDate;
                  if (initDate.isAfter(maxDate)) initDate = maxDate;
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: initDate,
                    firstDate: minDate,
                    lastDate: maxDate,
                    helpText: 'Pagado hasta',
                  );
                  if (picked != null) {
                    setS(() => pagadoHasta = picked);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.md, vertical: AppEspacio.md),
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: AppColores.borde(context)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_today_rounded, size: 18),
                      const SizedBox(width: 8),
                      // UI136-08: el texto manda en un
                      // Expanded con ellipsis — sin él, a
                      // 1,45× empujaba el icono de editar
                      // fuera de la caja.
                      Expanded(
                        child: Text(
                          pagadoHasta == null
                              ? 'Pagado hasta: —'
                              : 'Pagado hasta: ${pagadoHasta!.day.toString().padLeft(2, '0')}/'
                                  '${pagadoHasta!.month.toString().padLeft(2, '0')}/'
                                  '${pagadoHasta!.year}',
                          style: AppTexto.subtitulo,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.edit_rounded,
                          size: 16,
                          color: AppColores.textoSecundario(context)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          acciones: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar')),
            // Argón P1#16: limpiar la fecha (pagado_hasta a null).
            // 1.26 (auditoría de botones, MEDIA 3): antes este
            // botón cerraba el diálogo con «guardar» al instante:
            // un toque borraba la fecha de pago y encolaba el
            // cambio sin confirmación. Ahora pide confirmación
            // explícita, como toda acción destructiva de la app.
            // G-A-15 (1.39): solo se ofrece si HAY fecha que
            // limpiar — con pagado_hasta vacío el botón era un
            // callejón (confirmar «borrar» lo que ya es null).
            if (pagadoHasta != null)
            TextButton(
                onPressed: () async {
                  final confirma = await showDialog<bool>(
                    context: ctx,
                    builder: (c2) => AlertDialog(
                      title: const Text('¿Borrar la fecha de pago?'),
                      content: const Text(
                          'El cliente quedará SIN fecha de pago, '
                          'como si no hubiera pagado. El borrado '
                          'se aplica con el Guardar de este '
                          'diálogo, no antes. Esto no se puede '
                          'deshacer desde aquí.'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(c2, false),
                            child: const Text('Volver')),
                        FilledButton(
                            onPressed: () => Navigator.pop(c2, true),
                            style: FilledButton.styleFrom(
                                backgroundColor: AppColores.error),
                            child: const Text('Borrar fecha')),
                      ],
                    ),
                  );
                  if (confirma != true) return;
                  // 20×20 T3 · S03-31: el borrado solo MARCA
                  // la fecha como vacía en el diálogo — se
                  // aplica y sincroniza con el «Guardar» de
                  // fuera, como cualquier otro cambio de
                  // esta hoja (antes salía con true al
                  // instante y el null se aplicaba fuera del
                  // Guardar).
                  setS(() => pagadoHasta = null);
                },
                // 1.48 (F2A-03): un solo verbo para la misma
                // operación — «Borrar fecha» en la entrada y
                // en su confirmación (016-04).
                child: const Text('Borrar fecha')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.naranja,
                ),
                child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final phStr = pagadoHasta == null
        ? null
        : '${pagadoHasta!.year.toString().padLeft(4, '0')}-'
            '${pagadoHasta!.month.toString().padLeft(2, '0')}-'
            '${pagadoHasta!.day.toString().padLeft(2, '0')}';
    if (phStr == (c['pagado_hasta'] as String?)) {
      mostrarSnack(context, 'Sin cambios');
      return;
    }
    // Argón P1#16: al limpiar, el null va explícito en el payload
    // (payloadSensible omite las claves null y el servidor no
    // distinguiría «limpiar» de «sin cambio»).
    final payloadOp = phStr == null
        ? <String, dynamic>{
            'cliente_id': widget.clienteId,
            'pagado_hasta': null,
          }
        : payloadSensible(
            clienteId: widget.clienteId, pagadoHasta: phStr);
    // 1.50 (A6a-22 · ADJ-150-10): op + espejo en UNA transacción.
    final locSens = LocalDb.instance;
    final dSens = await locSens.db;
    await dSens.transaction((txn) async {
      await locSens.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'update_cliente_sensible',
        payload: payloadOp,
        txn: txn,
      );
      if (phStr != null) {
        await locSens
            .updateMirrorPagadoHasta(widget.clienteId, phStr, txn: txn);
      } else {
        // Argón P1#16: la limpieza también baja al espejo (null, no
        // quedarse con la fecha vieja hasta el próximo pull).
        await locSens.updateMirrorBasico(
            widget.clienteId, {'pagado_hasta': null},
            txn: txn);
      }
    });
    if (!mounted) return;
    mostrarSnack(context, 'Cambios guardados', significado: SignificadoChip.exito);
    _cargar();
    SyncEngine.instance.push();
  }

  // 1.50 (A6a-18): también bajo la guardia única.
  Future<void> _editarNotas() => _conGuardaFicha(_editarNotasFlujo);

  Future<void> _editarNotasFlujo() async {
    final c = _c;
    if (c == null) return;
    // 1.24 Bloque 3: las notas viajan como editar_cliente.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canEditarFichas, 'editar fichas')) {
      return;
    }
    final notaTexto = await showDialog<String>(
      context: context,
      builder: (ctx) =>
          _DialogoNotasCliente(notasInicial: '${c['notas'] ?? ''}'),
    );
    if (notaTexto == null || !mounted) return;
    final notaLimpia = notaTexto.trim();
    // 1.25 Panel 9: la nota anterior viaja en la op para el
    // registro antes → después de la Auditoría.
    final payloadNotas = <String, dynamic>{
      'cliente_id': widget.clienteId,
      'notas': notaLimpia.isEmpty ? null : notaLimpia,
    };
    final antesNotas = antesEdicionCliente(_c, payloadNotas);
    if (antesNotas.isNotEmpty) payloadNotas['antes'] = antesNotas;
    // 1.50 (A6a-22 · ADJ-150-10): op + espejo en UNA transacción.
    final locNotas = LocalDb.instance;
    final dNotas = await locNotas.db;
    await dNotas.transaction((txn) async {
      await locNotas.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'editar_cliente',
        payload: payloadNotas,
        txn: txn,
      );
      // Argón #7B-2: reflejo optimista o _cargar() relee la nota vieja.
      await locNotas.updateMirrorBasico(widget.clienteId, {
        'notas': notaLimpia.isEmpty ? null : notaLimpia,
      }, txn: txn);
    });
    if (!mounted) return;
    mostrarSnack(context, 'Nota guardada', significado: SignificadoChip.exito);
    _cargar();
    SyncEngine.instance.push();
  }

  /// Elige un teléfono de los contactos del teléfono (v1.0.11).
  /// Devuelve el número en formato cubano (8 dígitos) o null.
  Future<String?> _elegirDeContactos(BuildContext ctx) async {
    // 1.50 (A6a-25): los intents de plataforma (permiso y
    // selector de contactos) van envueltos: una excepción del
    // canal ya no tumba el flujo en silencio.
    bool permiso;
    try {
      permiso = await FlutterContacts.requestPermission(readonly: true);
    } catch (e) {
      AppLog.error('ficha elegir de contactos (permiso)', '$e');
      if (ctx.mounted) {
        mostrarSnack(ctx, 'No se pudo abrir los contactos', significado: SignificadoChip.error);
      }
      return null;
    }
    // Pedir permiso
    if (!permiso) {
      if (ctx.mounted) {
        mostrarSnack(ctx, 'Sin permiso de contactos no se puede elegir', significado: SignificadoChip.alerta);
      }
      return null;
    }
    // Abrir el selector nativo de contactos
    Contact? contacto;
    try {
      contacto = await FlutterContacts.openExternalPick();
    } catch (e) {
      AppLog.error('ficha elegir de contactos (selector)', '$e');
      if (ctx.mounted) {
        mostrarSnack(ctx, 'No se pudo abrir los contactos', significado: SignificadoChip.error);
      }
      return null;
    }
    if (contacto == null) return null;
    // Tomar el primer número móvil válido
    for (final tel in contacto.phones) {
      var d = tel.number.replaceAll(RegExp(r'\D'), '');
      if (d.startsWith('53') && d.length > 8) {
        d = d.substring(2);
      }
      if (d.length == 8 && validarTelefono(d)) {
        return d;
      }
    }
    if (ctx.mounted) {
      mostrarSnack(ctx, 'El contacto "${contacto.displayName}" no tiene un móvil cubano válido', significado: SignificadoChip.alerta);
    }
    return null;
  }

  /// Muestra la foto en grande al tocarla (v1.0.11).
  /// Abre la pestaña de Progreso del cliente (la usan la
  /// fila de última medida, la tarjeta de acciones y el
  /// pendiente «sin medición» de M4-B4).
  void _abrirProgreso() {
    final cli = _c;
    Navigator.push(
      context,
      RutaIron(
        builder: (_) => PestanaProgreso(
          clienteId: '${widget.clienteId}',
          nombreCliente: '${cli?['nombre'] ?? ''}',
        ),
      ),
    );
  }

  void _verFotoGrande() {    final f = _foto;
    if (f == null) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(AppEspacio.lg),
        child: GestureDetector(
          onTap: () => Navigator.of(ctx).pop(),
          // 1.36 H-B1 (136-471): si el archivo falla, se
          // dice «Foto no disponible» (y el toque sigue
          // cerrando), no un hueco roto en silencio.
          child: Image.file(
            f,
            fit: BoxFit.contain,
            // 1.49 (A6a-07): el visor nunca pinta más ancho
            // que la pantalla física — acotado a ese ancho.
            cacheWidth: (MediaQuery.sizeOf(ctx).width *
                    MediaQuery.devicePixelRatioOf(ctx))
                .round(),
            errorBuilder: (_, __, ___) => const Center(
              child: Text('Foto no disponible',
                  style: TextStyle(color: Colors.white)),
            ),
            frameBuilder: (_, hijo, __, ___) =>
                widget.origenHero == null
                    ? ClipRRect(
                        borderRadius:
                            BorderRadius.circular(AppRadio.lg),
                        child: hijo,
                      )
                    // 1.36 FICHA (136-224): la foto grande
                    // nace de la credencial con su Hero
                    // (continuidad de crecimiento).
                    : Hero(
                        tag: tagHeroCliente(
                            widget.origenHero!, widget.clienteId),
                        flightShuttleBuilder: shuttleHeroCredencial,
                        child: ClipRRect(
                          borderRadius:
                              BorderRadius.circular(AppRadio.lg),
                          child: hijo,
                        ),
                      ),
          ),
        ),
      ),
    );
  }

  /// ¿El cliente tiene foto? (v1.0.15; etapa 4 · F2)
  ///
  /// Antes solo miraba el caché local de ESTE teléfono: si la
  /// foto no estaba cacheada en ese momento, la opción «Eliminar
  /// foto» no aparecía aunque el cliente tuviera foto (reporte
  /// de campo con Yunieski Garrido). Ahora, en orden:
  /// 1) La intención local pendiente manda (deriva de las colas
  ///    persistentes): eliminar encolado -> no tiene; foto en la
  ///    cola de subida -> sí tiene. Sobrevive a cerrar la ficha.
  /// 2) El espejo: foto_storage no vacío (la misma fuente que usa
  ///    la ficha para mostrarla; cubre fotos del bot y de la APK).
  /// 3) La foto en pantalla (_foto), p. ej. recién puesta.
  /// La caché sola ya no prueba existencia (puede ser huérfana).
  /// Semántica offline: «hay una foto efectiva conocida que se
  /// puede eliminar»; la op del servidor tolera que ya no haya.
  Future<bool> _tieneFoto() async {
    try {
      final intencion =
          await LocalDb.instance.ultimaIntencionFoto(widget.clienteId);
      if (intencion == 'eliminar') return false;
      if (intencion == 'poner') return true;
      final storage = _c?['foto_storage'] as String?;
      if (storage != null && storage.isNotEmpty) return true;
      return _foto != null;
    } catch (_) {
      // Ni siquiera el respaldo omite el espejo (panel).
      final storage = _c?['foto_storage'] as String?;
      return (storage != null && storage.isNotEmpty) ||
          _foto != null;
    }
  }

  /// Elimina la foto del cliente (v1.0.15). 1.34 (G-1):
  /// su ÚNICA entrada es la rama «eliminar» de
  /// _cambiarFotoFlujo, ya bajo la guarda de _cambiarFoto
  /// (no hay botón directo a este flujo).
  Future<void> _eliminarFotoFlujo() async {
    // 1.24 Bloque 3: eliminar_foto cuelga de can_editar_fichas.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canEditarFichas, 'editar fichas')) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Eliminar foto',
        iconoTitulo: Icons.delete_outline_rounded,
        contenido: const Text(
            '¿Eliminar la foto de este cliente? Esta acción se sincronizará.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColores.error,
                  foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 1.50 (A6a-27): la op se encola PRIMERO y la UI solo se
    // mueve si la cola aceptó: antes la foto se quitaba de
    // pantalla antes de encolar y un fallo de cola la dejaba
    // «eliminada» en pantalla para resucitar al recargar.
    try {
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'eliminar_foto',
        payload: {'cliente_id': widget.clienteId},
      );
    } catch (e) {
      AppLog.error('ficha eliminar foto (encolar)', '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo eliminar la foto. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    // Invalida cualquier descarga en vuelo y quita la foto de
    // pantalla (etapa 4 · F2).
    _fotoGen++;
    setState(() {
      _foto = null;
      // FOTO-IMPL-4: sin foto no hay confirmación que esperar.
      _estadoFoto = null;
      // 1.29 (FB-04): eliminada = verificado sin foto.
      _tieneFotoVerificado = false;
    });
    // Limpia el caché local
    // 20×20 T3 · S03-38: las invalidaciones van CERCADAS:
    // si una lanza, el tombstone y el push de la op ya
    // encolada ocurren igual (antes un fallo aquí dejaba
    // la foto «eliminada» sin tombstone ni empuje).
    try {
      await FotoCache.instance.invalidar('bot/${widget.clienteId}.jpg');
      await FotoCache.instance.invalidar('apk/${widget.clienteId}.jpg');
    } catch (e) {
      AppLog.error('ficha', 'invalidar_cache_foto_fallo', d: '$e');
    }
    // Tombstone de sesión (panel Terra): si la BD se bloquea al
    // reabrir la ficha, la intención no se puede leer y sin esto
    // la foto resucitaría.
    LocalDb.marcarFotoEliminadaSesion(widget.clienteId);
    if (!mounted) return;
    mostrarSnack(context, 'Foto eliminada', significado: SignificadoChip.exito);
    SyncEngine.instance.push();
  }

  /// FOTO-IMPL-4: reintento de la foto en error desde la
  /// etiqueta de la cabecera: reactiva sus filas de la cola
  /// y dispara el push (que drena la cola de fotos).
  // 1.50 (A6a-33): guarda de reentrada del reintento de foto.
  bool _reintentandoFoto = false;

  Future<void> _reintentarFoto() async {
    if (_reintentandoFoto) return;
    _reintentandoFoto = true;
    try {
      final n = await FotosColaService.instance
          .reintentarFotoEntidad(clienteId: widget.clienteId);
      if (!mounted) return;
      if (n > 0) {
        setState(() => _estadoFoto = 'en_cola');
        SyncEngine.instance.push();
      } else {
        // 1.50 (A6a-33): 0 filas = nada que reencolar: se
        // avisa en vez de dejar el aviso congelado e inerte.
        mostrarSnack(context,
            'No hay ninguna foto pendiente de reintentar.',
            significado: SignificadoChip.alerta);
      }
    } catch (e) {
      AppLog.error('ficha reintentar foto', '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo reintentar la subida de la foto.',
            significado: SignificadoChip.error);
      }
    } finally {
      _reintentandoFoto = false;
    }
  }

  /// Cambia la foto del cliente: cámara, galería o eliminar (v1.0.15).
  Future<void> _cambiarFoto() async {
    // 1.34 (G-1): guarda de reentrada — un toque = un
    // diálogo, siempre (ver _fotoDialogoEnCurso). La
    // señal visual la da la cabecera vía fotoOcupada.
    if (_fotoDialogoEnCurso) return;
    _fotoDialogoEnCurso = true;
    if (mounted) setState(() {});
    try {
      await _cambiarFotoFlujo();
    } finally {
      _fotoDialogoEnCurso = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _cambiarFotoFlujo() async {
    // 1.24 Bloque 3: la foto de ficha cuelga de can_editar_fichas.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canEditarFichas, 'editar fichas')) {
      return;
    }
    final tieneFoto = await _tieneFoto();
    if (!mounted) return;
    final origen = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Foto del cliente',
        iconoTitulo: Icons.photo_camera_rounded,
        contenido: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading:
                  const Icon(Icons.photo_camera_rounded, size: 24),
              title: const Text('Tomar foto'),
              onTap: () =>
                  Navigator.pop(ctx, 'camera'),
            ),
            ListTile(
              leading:
                  const Icon(Icons.photo_library_rounded, size: 24),
              title: const Text('Elegir de la galería'),
              onTap: () =>
                  Navigator.pop(ctx, 'gallery'),
            ),
            if (tieneFoto)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    size: 24, color: AppColores.error),
                title: const Text('Eliminar foto',
                    style: TextStyle(color: AppColores.error)),
                onTap: () =>
                    Navigator.pop(ctx, 'eliminar'),
              ),
          ],
        ),
      ),
    );
    if (origen == null || !mounted) return;
    if (origen == 'eliminar') {
      // Flujo interno: la guarda ya la tomó _cambiarFoto.
      await _eliminarFotoFlujo();
      return;
    }
    final src = origen == 'camera'
        ? ImageSource.camera
        : ImageSource.gallery;
    // 1.29 (fijo de campo): el flujo vive en el helper compartido
    // elegirFotoEditada — esta copia no tenía try/catch y un error
    // del selector (already_active por una petición colgada)
    // mataba el toque en silencio, igual que en Inscribir.
    // 1.32 (Compuerta 5): la petición registra su contexto
    // (flujo + cliente) para el gancho de rehidratación.
    final editada = await elegirFotoEditada(context, src,
        flujoFoto: 'ficha_cliente',
        entidadIdFoto: '${widget.clienteId}');
    if (editada == null) {
      // 1.34 (G-1): el null de la guarda global de
      // foto_elegir (otro flujo de foto en curso) ya no
      // muere en silencio: si la guarda sigue tomada al
      // volver, ESTE null es suyo y se avisa; si viene
      // libre, fue la cancelación del usuario o un fallo
      // que el propio helper ya anunció con su SnackBar.
      if (mounted && elegirFotoEnCurso) {
        mostrarSnack(context,
            'Ya hay una petición de foto en curso, espera a que termine',
            significado: SignificadoChip.info);
      }
      return;
    }
    if (!mounted) return;
    // v1.2.9: usar la cola persistente (no fotos_pendientes).
    // 1.50 (A6a-27): si encolar falla, se anuncia y la UI no
    // da la foto por cambiada (antes el fallo escapaba sin
    // captura útil).
    final opUuid = const Uuid().v4();
    try {
      await FotosColaService.instance.encolarFoto(
        opUuid: opUuid,
        clienteId: widget.clienteId,
        rutaOriginal: editada.path,
      );
    } catch (e) {
      AppLog.error('ficha cambiar foto (encolar)', '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo guardar la foto. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
      }
      return;
    }
    // Una foto nueva deja sin efecto el tombstone de una
    // eliminación anterior en esta sesión.
    LocalDb.limpiarFotoEliminadaSesion(widget.clienteId);
    if (!mounted) return;
    _fotoGen++;
    setState(() {
      _foto = editada;
      // FOTO-IMPL-4: la foto nueva nace sin confirmar.
      _estadoFoto = 'en_cola';
      // 1.29 (FB-04): foto recién puesta = verificado con foto.
      _tieneFotoVerificado = true;
    });
    mostrarSnack(context, 'Foto actualizada', significado: SignificadoChip.exito);
    SyncEngine.instance.push();
  }

  /// Renovación rápida: 1 mes en efectivo (punto 30). Panel 1.9:
  /// pasa por preview + recibo con deshacer como todo cobro, y
  /// bloquea Cuenta a la Casa igual que _pagar.
  // 1.28 (M4-A5/R2M4-H7): misma guarda compartida que
  // _pagar — renovar también termina en un diálogo de
  // cobro y sus awaits previos quedaban desprotegidos.
  // P-GES-34 (1.48): la guarda compartida es la única.
  Future<void> _renovar() => _conGuardaFicha(_renovarFlujo);

  Future<void> _renovarFlujo() async {
    // Panel 1.9 (Luna BLOQUEANTE): la renovación rápida NO puede
    // saltarse el preview ni el bloqueo Casa: antes encolaba
    // pago_mensual directo y el botón se mostraba con solo estar
    // vencido (una Cuenta a la Casa vencida podía cobrarse).
    // Ahora bloquea Casa y pasa por el mismo preview + recibo
    // con deshacer 15 s que el cobro normal (preámbulo común en
    // _prepararCobroFicha, 1.50 A6a-13).
    final c = await _prepararCobroFicha();
    if (c == null || !mounted) return;
    // Yunque 2.34 (D-3): guarda espejo del predicado único —
    // en pausa el vencimiento no corre y no se renueva (la
    // barra ya no lo ofrece; esta es la segunda puerta para
    // cualquier otra vía que llegue aquí).
    if ((c['estado'] as String?) == 'congelado' ||
        _enPausaCongelacion) {
      mostrarSnack(context,
          'Está en congelación: el vencimiento no corre. '
          'Reanuda la mensualidad antes de renovar.',
          significado: SignificadoChip.alerta);
      return;
    }
    // Ronda 3-9 #3: la renovación rápida cobra por el mismo motor
    // de precio que el diálogo (especial > menores > estándar).
    // Antes leía el ajuste global fijo (2000) e ignoraba la
    // tarifa especial en efectivo y la de menores (1500).
    final precio = await precioCobroParaCliente(
      cliente: c,
      periodo: 'mensual',
      metodo: 'efectivo',
    );
    if (!mounted) return;
    final mensual = precio.monto;
    final nuevo =
        previewHastaDias(c['pagado_hasta'] as String?, 30);
    final payload = payloadRenovacionRapida(
      clienteId: widget.clienteId,
      mensualidad: mensual,
      nuevoVencimiento: nuevo,
      fecha: isoHabana(ahoraHabana()).substring(0, 10), // v1.3.3 (Argón): hora de La Habana
      esDueno: AuthService().isOwner,
      tipoId: precio.escalon == 'menores' ? 'menores' : null,
    );
    await _aplicarCobroFicha(payload, '${c['nombre'] ?? ''}');
  }

  Future<void> _aPapelera() => _conGuardaFicha(_aPapeleraFlujo);

  Future<void> _aPapeleraFlujo() async {
    // Yunque 2.34 (D-1): segunda puerta del patrón C5-4 — la
    // tarjeta ya no ofrece la acción a otros roles. La op
    // cambiar_estado es SOLO del dueño en el servidor: la del
    // entrenador se rechazaba en silencio y el cliente
    // volvía a las listas al sincronizar.
    if (!AuthService().isOwner) {
      if (!mounted) return;
      mostrarSnack(context,
          'Enviar a la papelera es solo del dueño: '
          'cambiar el estado de un cliente no lo puede '
          'aplicar el servidor desde una cuenta de entrenador.',
          significado: SignificadoChip.alerta);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Enviar a papelera',
        iconoTitulo: Icons.delete_outline_rounded,
        contenido: const Text(
            'El cliente quedará inactivo y no aparecerá en las listas. '
            'Podrás recuperarlo desde la Papelera.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColores.naranja,
              ),
              child: const Text('Enviar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 1.50 (A6a-22 · ADJ-150-10): op + espejo en UNA transacción.
    final locPap = LocalDb.instance;
    final dPap = await locPap.db;
    await dPap.transaction((txn) async {
      await locPap.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'cambiar_estado',
        payload: {'cliente_id': widget.clienteId, 'estado': 'inactivo'},
        txn: txn,
      );
      // Argón #7B-2: reflejo optimista o el cliente sigue activo en
      // las listas locales hasta sincronizar.
      await locPap.updateMirrorBasico(
          widget.clienteId, {'estado': 'inactivo'},
          txn: txn);
    });
    if (!mounted) return;
    mostrarSnack(context, 'Enviado a la papelera', significado: SignificadoChip.exito);
    Navigator.of(context).pop();
    SyncEngine.instance.push();
  }

  Future<void> _eliminarDefinitivo() =>
      _conGuardaFicha(_eliminarDefinitivoFlujo);

  /// 1.51 (Pieza A de campo, orden expresa de Jc 2026-12-15):
  /// eliminar definitivamente DESDE la ficha, con la
  /// maquinaria viva de la Papelera, paso a paso: la misma
  /// doble confirmación («Eliminar definitivamente» →
  /// «Eliminar para siempre», luego «¿Seguro?» → «Sí,
  /// eliminar»), el mismo aviso de fiado, el mismo selector
  /// de modo compartido (elegirModoEliminacion) y la misma
  /// transacción al encolar: op eliminar_cliente con
  /// payloadOpEliminarCliente y, según el modo, borrado del
  /// espejo ('todo') o marcado como cáscara 'eliminado'
  /// ('conservar'). Al terminar, la ficha se cierra, como
  /// cuando el cliente se va a la papelera.
  Future<void> _eliminarDefinitivoFlujo() async {
    // Solo dueño: el Panel ni se construye con otro rol y
    // esta es la segunda puerta, como en la Papelera.
    if (!AuthService().isOwner) return;
    final c = _c;
    if (c == null) return;
    final nombre = '${c['nombre'] ?? ''}';
    // Primera confirmación (textos de la Papelera).
    final ok = await DialogoApp.confirmar(
      context,
      titulo: 'Eliminar definitivamente',
      mensaje: '¿Borrar PARA SIEMPRE? $nombre\n\n'
          'Esta acción no se puede deshacer. Solo el dueño puede hacerlo.',
      aceptar: 'Eliminar para siempre',
      icono: Icons.delete_forever_rounded,
      peligro: true,
    );
    if (ok != true || !mounted) return;
    // Segunda confirmación (textos de la Papelera).
    final ok2 = await DialogoApp.confirmar(
      context,
      titulo: '¿Seguro?',
      mensaje:
          'Última oportunidad. Los datos se borrarán permanentemente.',
      aceptar: 'Sí, eliminar',
      icono: Icons.warning_amber_rounded,
      peligro: true,
    );
    if (ok2 != true || !mounted) return;
    // Aviso de fiado: la misma lectura y la misma letra que
    // en la Papelera (al conservar, la deuda se da por
    // incobrable); si la lectura FALLA, el aviso de deuda no
    // comprobada viaja al diálogo de modo, no se sigue como
    // «sin deuda».
    String? avisoFiado;
    try {
      final f = await LocalDb.instance
          .fiadoPendienteDeCliente(widget.clienteId);
      final cup = f['CUP'] ?? 0;
      final usd = f['USD'] ?? 0;
      final partes = <String>[
        if (cup > 0) '${fmtMonto(cup)} CUP',
        if (usd > 0) '${fmtMonto(usd)} USD',
      ];
      if (partes.isNotEmpty) {
        avisoFiado = '⚠️ Hay fiados pendientes por '
            '${partes.join(' y ')}: al eliminar conservando, las '
            'deudas se darán por incobrables.';
      }
    } catch (e) {
      AppLog.error('ui', 'ficha_fiados_fallo', d: '$e');
      avisoFiado = '⚠️ No se pudo comprobar si este cliente '
          'tiene fiados pendientes: la lectura de deudas falló. '
          'Si eliminas conservando, una deuda no vista se daría '
          'por incobrable sin avisar.';
    }
    if (!mounted) return;
    final modo = await elegirModoEliminacion(
      context,
      titulo: '¿Cómo eliminar?',
      avisoFiado: avisoFiado,
    );
    if (modo == null || !mounted) return;
    // Borrado optimista atómico, como en la Papelera: la op
    // y el reflejo en el espejo van en la MISMA transacción.
    final loc = LocalDb.instance;
    final db = await loc.db;
    try {
      await db.transaction((txn) async {
        await loc.queueOp(
          opUuid: const Uuid().v4(),
          tipo: 'eliminar_cliente',
          payload:
              payloadOpEliminarCliente(clienteId: widget.clienteId, modo: modo),
          txn: txn,
        );
        if (modo == 'todo') {
          await loc.deleteMirror('clientes', widget.clienteId, txn: txn);
        }
        if (modo == 'conservar') {
          await loc.updateMirrorEstado(widget.clienteId, 'eliminado',
              txn: txn);
        }
      });
    } catch (e) {
      AppLog.error('ui', 'ficha_eliminar_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context, 'No se pudo eliminar: ${mensajeErrorAmable(e)}', significado: SignificadoChip.error);
      }
      return;
    }
    if (!mounted) return;
    mostrarSnack(context, modo == 'conservar'
            ? 'Eliminado conservando estadísticas'
            : 'Eliminado definitivamente', significado: SignificadoChip.exito);
    Navigator.of(context).pop();
    SyncEngine.instance.push();
  }

  /// Congelar/descongelar membresía (v1.0.9).
  /// El cliente congelado no aparece en vencidos.
  /// Yunque 1.34 (C5-4): vía LEGADA — solo dueño (la tarjeta
  /// ni la ofrece a otros roles y esta guarda es la segunda
  /// puerta); el entrenador congela por el sistema nuevo.
  Future<void> _congelar() => _conGuardaFicha(_congelarFlujo);

  Future<void> _congelarFlujo() async {
    if (!AuthService().isOwner) {
      if (!mounted) return;
      mostrarSnack(context,
          'Solo el dueño congela directamente desde la ficha; '
          'las congelaciones del entrenador van por solicitud.',
          significado: SignificadoChip.alerta);
      return;
    }
    final esCongelado = (_c?['estado'] as String?) == 'congelado';
    // (1.39 G-A-57) Al DESCONGELAR, la misma guarda que en
    // la lista de Congelados: si el cliente tiene una
    // congelación APROBADA viva, la vía legada sola dejaba
    // la pausa aprobada en el servidor y sus días se
    // materializaban sobre un cliente ya activo. El espejo
    // ilegible NO es «sin pausa»: sin comprobarlo no se
    // descongela.
    var aprobadas = const <CongelacionGestion>[];
    if (esCongelado) {
      final pausas = await CongelacionesService.instance
          .aprobadasDeCliente(widget.clienteId);
      if (!mounted) return;
      if (!pausas.ok) {
        mostrarSnack(context,
            'No se pudo comprobar si ${_c?['nombre']} tiene '
            'una congelación aprobada. Inténtalo de nuevo.',
            significado: SignificadoChip.error);
        return;
      }
      aprobadas = pausas.datos;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: esCongelado ? 'Descongelar' : 'Congelar mensualidad',
        iconoTitulo: Icons.ac_unit_rounded,
        contenido: Text(esCongelado
            ? aprobadas.isEmpty
                ? '¿Reactivar la mensualidad de ${_c?['nombre']}? Volverá a contar el vencimiento.'
                : '¿Reactivar la mensualidad de ${_c?['nombre']}? Volverá a contar el vencimiento. Tiene una congelación aprobada: al reactivar también se cierra y sus días se le devuelven al sincronizar.'
            : '¿Congelar la mensualidad de ${_c?['nombre']}? No aparecerá en vencidos mientras esté congelada.'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColores.naranja,
              ),
              child: Text(esCongelado ? 'Descongelar' : 'Congelar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // (1.39 G-A-57) Con pausa aprobada: PRIMERO el cierre
    // por la vía oficial (la misma RPC de la bandeja). Si
    // el cierre falla NO se encola cambiar_estado: el
    // cliente sigue congelado y la pausa viva, y el dueño
    // puede reintentar.
    if (esCongelado && aprobadas.isNotEmpty) {
      final cierre = await CongelacionesService.instance
          .cerrarAprobadas(aprobadas,
              cerradoPorNombre: AuthService().displayName);
      if (!cierre.ok) {
        AppLog.error('ficha', 'descongelar_cierre_fallo',
            d: '${cierre.error ?? ''}');
        if (mounted) {
          mostrarSnack(context,
              'No se pudo descongelar. '
              '${mensajeCerrarCongelacionFallido(cierre.error)}',
              significado: SignificadoChip.error);
        }
        return;
      }
      if (!mounted) return;
    }
    // 1.50 (A6a-22 · ADJ-150-10): op + espejo en UNA transacción.
    final locCong = LocalDb.instance;
    final dCong = await locCong.db;
    await dCong.transaction((txn) async {
      await locCong.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'cambiar_estado',
        payload: {
          'cliente_id': widget.clienteId,
          'estado': esCongelado ? 'activo' : 'congelado'
        },
        txn: txn,
      );
      // Argón #7B-2: reflejo optimista o _cargar() relee el estado viejo.
      await locCong.updateMirrorBasico(widget.clienteId,
          {'estado': esCongelado ? 'activo' : 'congelado'},
          txn: txn);
    });
    if (!mounted) return;
    mostrarSnack(context, esCongelado
            ? aprobadas.isEmpty
                ? 'Mensualidad descongelada'
                : 'Mensualidad descongelada · congelación cerrada'
            : 'Mensualidad congelada', significado: SignificadoChip.exito);
    _cargar();
    SyncEngine.instance.push();
  }

  /// Corregir pago (solo admin): editar monto/fecha o anular, con doble
  /// confirmación y MOTIVO obligatorio (v1.10.0, Bloque 2, Argón
  /// ajuste 4: ninguna corrección contable sin motivo registrado).
  /// Ventas cerradas y adelantos aplicados NO tienen edición inline
  /// en la ficha (nunca la tuvieron): van por sus flujos de reverso.
  /// Encola 'editar_pago' / 'anular_pago'.
  /// P-GES-34 (1.48): corregir pago no llevaba guarda de
  /// reentrada; ahora pasa por la guardia única de la ficha.
  Future<void> _corregirPago(Map<String, dynamic> p) =>
      _conGuardaFicha(() => _corregirPagoFlujo(p));

  Future<void> _corregirPagoFlujo(Map<String, dynamic> p) async {
    final pagoId = p['id'] as int?;
    if (pagoId == null) return;
    // 1.24 Bloque 3: editar/anular pagos cuelga de
    // can_cobrar_pagos en el servidor.
    if (!await permisoOperativoOkConRefresco(
        context, () => PermisosEntrenador().canCobrarPagos, 'corregir pagos')) {
      return;
    }
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Corregir pago',
        iconoTitulo: Icons.edit_rounded,
        contenido: Text(
            // 20×20 T3 · S03-43: el método también va en
            // este primer diálogo (la anulación y la
            // confirmación ya lo enseñaban; aquí faltaba).
            '${fmtMonto(p['monto'])} CUP — ${fmtFecha(p['fecha'] as String?)} — ${etiquetaMetodoPagoFicha('${p['metodo'] ?? ''}')}'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'editar'),
              child: const Text('Editar monto/fecha')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'anular'),
              child: const Text('Anular pago',
                  style: TextStyle(color: AppColores.error))),
        ],
      ),
    );
    if (accion == null || !mounted) return;

    if (accion == 'anular') {
      // 1.32 (O2F2, Pieza 4): la anulación se confirma
      // DESLIZANDO en su hoja (antes un botón «Sí, anular»
      // al alcance de un toque accidental).
      final motivoTexto = await _DialogoAnularPagoFicha.mostrar(
        context,
        // 1.50 (B2b-02): el resumen sale del pago REAL que
        // se está corrigiendo (importe, fecha y método).
        resumenPago: '${fmtMonto(p['monto'])} CUP · '
            '${fmtFecha(p['fecha'] as String?)} · '
            '${etiquetaMetodoPagoFicha('${p['metodo'] ?? ''}')}',
      );
      if (motivoTexto == null || !mounted) return;
      final motivo = motivoTexto.trim();
      if (motivo.isEmpty) {
        mostrarSnack(context, 'Falta el motivo de la anulación.', significado: SignificadoChip.alerta);
        return;
      }
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'anular_pago',
        payload: {'pago_id': pagoId, 'motivo': motivo},
      );
      // 1.39 (Argón M2-04): sin esto, el pagado_hasta del
      // espejo quedaba fantasma hasta el pull y la ficha
      // seguía «AL DÍA» por el pago anulado.
      await recomputarPagadoHastaLocal(widget.clienteId);
      if (!mounted) return;
      mostrarSnack(context, 'Pago anulado', significado: SignificadoChip.exito);
      _cargar();
      SyncEngine.instance.push();
      return;
    }

    // editar monto/fecha/método (v1.0.12: método incluido)
    // 1.25 T117 (F1-43): corte con guarda — una fecha
    // presente pero corta lanzaba RangeError al abrir.
    final fechaCrudaP = (p['fecha'] as String? ?? '');
    final datos = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => _DialogoEditarPagoFicha(
        // 1.39 (Argón M2-01): el monto inicial viaja CRUDO,
        // sin agrupar miles — precargar «2.000» (fmtMonto)
        // y re-parsearlo como decimal dejaba el pago en
        // 2.0 CUP al editar sin tocar el monto.
        montoInicial: fmtMontoEditable(p['monto']),
        fechaInicial: fechaCrudaP.length >= 10
            ? fechaCrudaP.substring(0, 10)
            : fechaCrudaP,
        // 20×20 T5 · S03-42: el método inicial es el del pago,
        // TAL CUAL ('' si no tiene): precargar «efectivo»
        // reclasificaba una transferencia o un pago sin
        // método en silencio al corregir cualquier otro dato.
        metodoInicial: '${p['metodo'] ?? ''}',
      ),
    );
    if (datos == null || !mounted) return;
    // 1.39 (Argón M2-01): parseo de la casa — '.' agrupa
    // miles y ',' es el decimal (parseMontoEditable).
    final monto = parseMontoEditable(datos['monto']!);
    final fecha = datos['fecha']!.trim();
    final motivo = (datos['motivo'] ?? '').trim();
    // SL-2 G03-9: la validación es la del selector (fecha
    // real de calendario vía fechaIsoEstricta), no un
    // RegExp de forma sobre texto tecleado.
    final fechaOk = fechaIsoEstricta(fecha) != null;
    if (monto == null || monto <= 0 || !fechaOk) {
      mostrarSnack(context, 'Monto o fecha inválidos', significado: SignificadoChip.alerta);
      return;
    }
    if (motivo.isEmpty) {
      mostrarSnack(context, 'Falta el motivo de la corrección.', significado: SignificadoChip.alerta);
      return;
    }
    // 20×20 T3 · S03-44: qué cambia de verdad en esta
    // corrección (la confirmación lo marca campo a campo).
    final montoAntes = (p['monto'] as num?)?.toDouble();
    final cambiaMonto = montoAntes == null || monto != montoAntes;
    final fechaAntesCruda = (p['fecha'] as String? ?? '');
    final fechaAntes = fechaAntesCruda.length >= 10
        ? fechaAntesCruda.substring(0, 10)
        : fechaAntesCruda;
    final cambiaFecha = fecha != fechaAntes;
    final cambiaMetodo =
        '${datos['metodo']}' != '${p['metodo'] ?? ''}';
    // 20×20 T5 · S03-42: el «De» de la confirmación dice la
    // verdad del dato — sin método se lee «Sin método», no
    // el «Otro» genérico de la etiqueta de la ficha.
    final metodoAntesTxt = (p['metodo'] == null || '${p['metodo']}'.isEmpty)
        ? 'Sin método'
        : etiquetaMetodoPagoFicha(p['metodo']);
    final confirma = await showDialog<bool>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Confirmar corrección',
        iconoTitulo: Icons.check_circle_rounded,
        contenido: Text(
            // 20×20 T3 · S03-44: antes → después visible,
            // cada dato en su línea y el que cambia,
            // marcado — fuera el texto plano corrido.
            'De: ${fmtMonto(p['monto'])} CUP — ${fmtFecha(p['fecha'] as String?)} — $metodoAntesTxt\n'
            'A: ${fmtMonto(monto)} CUP${cambiaMonto ? ' (cambia)' : ''} — ${fmtFecha(fecha)}${cambiaFecha ? ' (cambia)' : ''} — ${etiquetaMetodoPagoFicha(datos['metodo'])}${cambiaMetodo ? ' (cambia)' : ''}\n'
            'Motivo: $motivo'),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          // 1.50 (B2b-17): botón de la casa también al
          // confirmar la corrección (fuera ElevatedButton
          // naranja crudo).
          BotonPrimario(
              texto: 'Confirmar',
              expandido: false,
              onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (confirma != true || !mounted) return;
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'editar_pago',
      payload: {
        'pago_id': pagoId,
        'monto': monto,
        'fecha': fecha,
        'metodo': datos['metodo'],
        'motivo': motivo,
      },
    );
    // 1.39 (Argón M2-04): la fecha editada también mueve
    // la cadena: recomputo local del vencimiento.
    await recomputarPagadoHastaLocal(widget.clienteId);
    if (!mounted) return;
    mostrarSnack(context, 'Corrección guardada', significado: SignificadoChip.exito);
    _cargar();
    SyncEngine.instance.push();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    // 1.25 T04: SIN centinela. Antes, un pagado_hasta nulo
    // (cliente que nunca pagó) se convertía en 999999 días
    // y la ficha lo pintaba «AL DÍA» en verde. dias queda
    // anulable y cada uso decide: null = sin pagos.
    final dias = diasRestantes(c?['pagado_hasta'] as String?);
    // v1.7.0: Cuenta a la Casa (distintivo dorado; el predicado
    // vive en negocio.dart/LocalDb).
    final esCasa = c != null && esCuentaCasa(c);
    // Argón Clientes #3: una Cuenta a la Casa NUNCA está
    // vencida (no vence): sin esta guarda, la ficha pintaba el
    // badge «VENCIDO» (o uno de miles de días si nunca pagó)
    // sobre el chip dorado y activaba «Renovar 1 mes», que
    // rebotaba contra el bloqueo de Casa. Buscar ya lo hacía
    // bien (badge CASA); la ficha ahora coincide.
    // Cliente protegido (2026-10-26): marca del espejo local.
    final protegido = c != null && clienteEstaProtegido(c);
    // Bloque 1: marco de la foto en color de estado (3 dp): verde al día,
    // ámbar por vencer, rojo vencido, dorado Cuenta a la Casa.
    // 1.25 T13: congelado manda también en el anillo.
    final congelado =
        c != null && (c['estado'] as String?) == 'congelado';
    // Congelación 0.5 · Yunque B (YB-FLU-02): la pausa NUEVA
    // se fusiona con el congelado viejo en todo lo que es
    // vencimiento (anillo, línea de periodo y botón de
    // aviso): en pausa no corre vencimiento.
    final pausado = congelado || _enPausaCongelacion;
    // Congelación 0.5 · Yunque B (YB-FLU-02): la pausa NUEVA
    // en curso también apaga el «vencido» (no debe nada
    // mientras dura su pausa aprobada).
    // Yunque 2.34 (D-3): predicado ÚNICO (clienteVencidoCobrable)
    // — la versión de aquí excluía la pausa nueva pero no el
    // congelado legado.
    final vencido = c != null &&
        clienteVencidoCobrable(
            esCasa: esCasa, pausado: pausado, dias: dias);
    final colorMarco = esCasa
        // 1.36 H-B1 (136-473): dorado propio de la Casa.
        ? AppColores.casaMarco
        : pausado
            ? AppColores.info
            : dias == null
                ? AppColores.bannerGrisB // sin pagos: anillo neutro
                : dias < 0
                    ? AppColores.error
                    : dias <= 7
                        ? AppColores.alerta
                        : AppColores.exito;
    // 1.28 (M4-A17/R3M4-H10): una fila sin nombre se pinta
    // «Sin nombre», nunca el literal «null».
    // 1.48 (F2A-04): en carga/error el AppBar no titula
    // «…»: titula la pantalla (017-11).
    final nombre = c == null ? 'Ficha del cliente' : nombreVisibleCliente(c);
    // Cliente protegido (2026-10-26, diseño Argón): el entrenador
    // solo ve foto y nombre. Sin datos, sin botones, sin panel y
    // sin botón Cobrar abajo. Ver la foto en grande sí está
    // permitido: ver no es modificar.
    if (c != null && esVistaProtegida(c)) {
      return Scaffold(
        appBar: appBarIron( nombre),
        // 1.50 (A6a-31): la vista protegida es DESPLAZABLE con
        // el centrado conservado (ConstrainedBox de alto
        // mínimo): con fuente grande o pantalla baja la
        // Column con Spacer desbordaba.
        body: LayoutBuilder(
          builder: (ctxProt, consProt) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: consProt.maxHeight),
              child: Column(
          children: [
            // 1.41 (pieza 10): también aquí la sync en
            // curso es la línea fina, no la tarjeta.
            const _BandaSyncFicha(),
            Container(
              width: double.infinity,
              color: AppColores.naranja.withValues(alpha: 0.12),
              padding: const EdgeInsets.all(AppEspacio.md),
              child: const Row(
                children: [
                  Icon(Icons.lock_rounded, color: AppColores.naranja),
                  SizedBox(width: AppEspacio.sm),
                  Expanded(
                    child: Text(bannerClienteProtegido,
                        style: AppTexto.subtitulo),
                  ),
                ],
              ),
            ),
            // 1.36 FICHA (136-229): el bloque de identidad
            // se centra en el alto disponible: la vista
            // protegida ya no deja ~60 % de pantalla en
            // hueco vacío bajo el nombre.
            const Spacer(),
            GestureDetector(
              onTap: _foto != null ? _verFotoGrande : null,
              child: AvatarCliente(
                nombre: nombre,
                foto: _foto,
                tamano: TamanoAvatar.xl,
                iconoFallback: Icons.person_rounded,
                heroTag: widget.origenHero == null
                    ? null
                    : tagHeroCliente(
                        widget.origenHero!, widget.clienteId),
              ),
            ),
            const SizedBox(height: AppEspacio.md),
            Text(nombre, style: AppTexto.titulo),
            const Spacer(),
          ],
              ),
            ),
          ),
        ),
      );
    }
    // 1.28 (ítem fijo «ficha perezosa»): las secciones se
    // calculan UNA vez por build como (clave, versión,
    // widget); la lista perezosa de abajo solo CONSTRUYE las
    // visibles y la caché devuelve la instancia idéntica de
    // las que no cambiaron de versión.
    final items = c == null
        ? const <({String clave, Object version, Widget widget})>[]
        : _itemsFicha(
            context,
            c: c,
            esCasa: esCasa,
            pausado: pausado,
            vencido: vencido,
            dias: dias,
            colorMarco: colorMarco,
            nombre: nombre,
            protegido: protegido,
          );

    // 1.32: reparto de las secciones — cabecera FIJA + las
    // 3 pestañas. Los espaciadores siguen a la sección que
    // preceden. 1.34 Campo 2 (B-1): el corte es el marcador
    // _FinCabeceraFicha (antes era la posición de «qué le
    // falta»: la jerarquía nueva de la pestaña de pagos lo
    // libera — Membresía e Historial abren la pestaña y
    // «qué le falta» baja tras ellos).
    final corteFicha =
        items.indexWhere((it) => it.widget is _FinCabeceraFicha);
    final itemsCabecera =
        corteFicha < 0 ? items : items.sublist(0, corteFicha);
    final porPestana = <int, List<({String clave, Object version, Widget widget})>>{
      0: [],
      1: [],
      2: [],
    };
    if (corteFicha >= 0) {
      var pestanaEnCurso = 0;
      // El marcador mismo no entra en ninguna pestaña.
      for (final it in items.sublist(corteFicha + 1)) {
        if (it.widget is! SizedBox) {
          // 136-206: la decisión se memoiza por
          // (clave, versión); solo una versión nueva
          // re-decide recorriendo el subárbol.
          final memoFicha = _pestanaMemoFicha[it.clave];
          if (memoFicha != null && memoFicha.version == it.version) {
            pestanaEnCurso = memoFicha.pestana;
          } else {
            pestanaEnCurso = pestanaDeSeccionFicha(it.widget);
            _pestanaMemoFicha[it.clave] =
                (version: it.version, pestana: pestanaEnCurso);
          }
        }
        porPestana[pestanaEnCurso]!.add(it);
      }
    }
    final controladoresFicha = [
      _scrollFicha,
      _scrollFicha2,
      _scrollFicha3,
    ];
    // 1.36 FICHA (136-225): contador ÚNICO de la cascada
    // de apertura (la credencial primero): no reinicia
    // por pestaña ni por lista.
    var entradaGlobalFicha = 0;
    Widget itemFicha(
        ({String clave, Object version, Widget widget}) it, int indice,
        {bool uniforme = false}) {
      final seccion =
          _cacheSecciones.obtener(it.clave, it.version, () => it.widget);
      return RepaintBoundary(
        key: ValueKey('ficha_${it.clave}'),
        child: EntradaSeccionFicha(
          claveSeccion: it.clave,
          indice: _cascadaInicialFicha ? 0 : entradaGlobalFicha++,
          yaAnimadas: _seccionesAnimadas,
          // 1.50 (B2a-15): en las PESTAÑAS el ritmo vertical
          // es UNIFORME y lo pone itemFicha (padding inferior
          // md por sección): los SizedBox intercalados de
          // _seccionesCrudas dejan de ser secciones y se
          // resuelven a cero. La CABECERA no pasa por aquí
          // con uniforme: su separador explícito bajo
          // _FinCabeceraFicha es semántico y se conserva.
          child: !uniforme
              ? seccion
              : it.widget is SizedBox
                  ? const SizedBox.shrink()
                  : Padding(
                      padding:
                          const EdgeInsets.only(bottom: AppEspacio.md),
                      child: seccion),
        ),
      );
    }

    return Scaffold(
      appBar: appBarIron(
        nombre,
        acciones: [
          if (c != null) ...[
            // E3-F (F-A §1.4): Editar vive como icono
            // de la cabecera, junto a «Verificar con
            // servidor» — ya no es una fila de botones
            // en espacio permanente de la ficha.
            // 1.50 (B2a-04): Editar es el ÚNICO icono del
            // AppBar; «Verificar con servidor» bajó a la
            // banda de sync con su etiqueta.
            IconButton(
                tooltip: 'Editar',
                icon: const Icon(Icons.edit_rounded),
                onPressed: _editar),
          ],
        ],
      ),
      // Bloque 1: UN único botón Cobrar, fijo abajo (el de
      // cuerpo se eliminó; _pagar ya bloquea Casa internamente).
      // 1.25 T117 (F1-40): la barra inferior dice la
      // verdad ANTES del toque — a la Casa no se le ofrece
      // cobrar lo que no cobra (el botón llevaba a un
      // bloqueo tras el toque), y el congelado rotula su
      // estado en la propia barra.
      bottomNavigationBar: c == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppEspacio.lg,
                    AppEspacio.sm,
                    AppEspacio.lg,
                    AppEspacio.sm),
                child: esCasa
                    ? Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            vertical: AppEspacio.md),
                        decoration: BoxDecoration(
                          color: AppColores.alerta
                              .withValues(alpha: 0.12),
                          // 1.50 (B2a-14): el marco de la Casa
                          // es su token PROPIO casaMarco (no el
                          // alerta genérico: la Casa no es un
                          // aviso) y el radio se unifica con el
                          // de la barra compacta (lg).
                          borderRadius:
                              BorderRadius.circular(AppRadio.lg),
                          border:
                              Border.all(color: AppColores.casaMarco),
                        ),
                        // 1.48 (F2A-04): el sustituto de
                        // «Cobrar» para la Casa se lee como
                        // AVISO (icono de casa + texto), no
                        // como un botón muerto en el hueco del
                        // botón (017-13).
                        child: const Row(
                          mainAxisAlignment:
                              MainAxisAlignment.center,
                          children: [
                            Icon(Icons.home_rounded, size: 20),
                            SizedBox(width: AppEspacio.sm),
                            Flexible(
                              child: Text(
                                'Cuenta a la Casa — no cobra mensualidad',
                                textAlign: TextAlign.center,
                                style: AppTexto.subtitulo,
                              ),
                            ),
                          ],
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (pausado)
                            const Padding(
                              padding: EdgeInsets.only(
                                  bottom: AppEspacio.xs),
                              child: Text(
                                'Mensualidad en congelación · el vencimiento no corre',
                                style: AppTexto.secundario,
                              ),
                            ),
                          // 1.37 (CAMPO-G5): la barra fija
                          // reparte la acción del momento y
                          // la renovación rápida queda como
                          // secundaria junto a «Cobrar» con el
                          // cliente vencido. Hasta la 1.36
                          // el vencido SOLO tenía «Renovar»
                          // (atajo de mensual en efectivo) y
                          // el cobro completo — transferencia,
                          // semana, quincena, otro monto — no
                          // tenía botón en su ficha.
                          // 1.39 (Argón M2-03): con una
                          // transferencia por conciliar, la
                          // barra pintaba SOLO «Conciliar» y
                          // «Cobrar» desaparecía de la ficha
                          // entera — contra la Decisión 1 de
                          // la casa («Cobrar» es el primario
                          // de la ficha SIEMPRE). Hoy
                          // «Conciliar» va de SECUNDARIO junto
                          // a «Cobrar», como «Renovar»;
                          // accionDelMomentoFicha se conserva
                          // intacta y sigue decidiendo cuándo
                          // toca conciliar.
                          if (accionDelMomentoFicha(
                                esCasa: esCasa,
                                vencido: vencido,
                                hayTransferenciaPorConciliar:
                                    _ultimaTransferenciaPorConciliar !=
                                        null,
                                esDueno: AuthService().isOwner,
                                sinAcceso: false,
                              ) ==
                              'conciliar')
                            // 1.50 (B2a-03): con transferencia
                            // por conciliar Y vencido, «Renovar»
                            // se perdía (solo existía en la otra
                            // rama). Ahora: «Cobrar» SOLO en la
                            // primera fila y una SEGUNDA fila con
                            // Conciliar (+Renovar si vencido),
                            // ambos secundarios.
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                BotonPrimario(
                                    texto: 'Cobrar',
                                    icono: Icons.payments_rounded,
                                    onPressed: _pagar),
                                const SizedBox(height: AppEspacio.sm),
                                Row(
                                  children: [
                                    Expanded(
                                      child: BotonSecundario(
                                          texto: 'Conciliar',
                                          icono:
                                              Icons.fact_check_rounded,
                                          onPressed: () =>
                                              _conciliarDesdeHistorial(
                                                  _ultimaTransferenciaPorConciliar!)),
                                    ),
                                    if (vencido) ...[
                                      const SizedBox(
                                          width: AppEspacio.sm),
                                      Expanded(
                                        child: BotonSecundario(
                                            texto: 'Renovar',
                                            icono:
                                                Icons.refresh_rounded,
                                            onPressed: _renovar),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            )
                          else
                            Row(
                              children: [
                                Expanded(
                                  child: BotonPrimario(
                                      texto: 'Cobrar',
                                      icono: Icons.payments_rounded,
                                      onPressed: _pagar),
                                ),
                                if (vencido) ...[
                                  const SizedBox(
                                      width: AppEspacio.sm),
                                  // 1.38 (ARGON-137 B7): 136
                                  // era un ancho FIJO: con la
                                  // letra grande del sistema,
                                  // icono + «Renovar» no cabían
                                  // y el botón se recortaba.
                                  // Ahora 136 es el MÍNIMO y el
                                  // botón crece lo que el texto
                                  // necesite. IntrinsicWidth es
                                  // imprescindible:
                                  // BotonSecundario pide ancho
                                  // infinito y en una Row (ancho
                                  // sin acotar) un ConstrainedBox
                                  // a secas revienta el layout —
                                  // lo cazó el test de la pieza.
                                  // 20×20 T2 · S03-52: también
                                  // TECHO — sin máximo, con la
                                  // letra muy grande «Renovar»
                                  // crecía sin límite y dejaba
                                  // al protagonista «Cobrar» sin
                                  // aire; 208 conserva el margen
                                  // de crecimiento de la 1.38 y
                                  // garantiza la mayoría de la
                                  // fila al cobro.
                                  IntrinsicWidth(
                                    child: ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(
                                              minWidth: 136,
                                              maxWidth: 208),
                                      child: BotonSecundario(
                                          texto: 'Renovar',
                                          icono:
                                              Icons.refresh_rounded,
                                          onPressed: _renovar),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          // 1.34 Campo 2 (B-1, orden de Jc
                          // 2026-11-14): «Repetir último
                          // cobro» SALE de la ficha — en el
                          // día a día no se usa y ocupaba la
                          // barra del cobro. Cobrar sigue en
                          // 1 toque con su Preview de
                          // siempre; la selección de repetición
                          // (seleccionRepetirCobro) queda en
                          // dialogo_pago.dart sin llamador.
                          // 1.37 (137-25): la rama entera se
                          // retira por fin de ambos archivos.
                        ],
                      ),
              ),
            ),
      body: Column(
        children: [
          // 1.35 (CAMPO-1, corrección de la reconciliación):
          // la banda de sync de la ficha se pliega CON la
          // cabecera — al bajar, se recoge a cero y el
          // contenido gana también su alto; al volver arriba
          // reaparece entera. La regla de CAMPO-13 queda
          // intacta: con la cabecera desplegada la banda
          // sigue siendo la voz de sync de esta ruta suelta.
          // Con la cabecera compacta, su toque vive en el
          // icono de estado de la barra compacta (ver
          // _barraCompactaFicha): ninguna función se pierde.
          // 1.36 FICHA (136-197): la banda de sync ya NO
          // abre el cuerpo de la ficha: la identidad del
          // cliente es lo primero; la banda vive bajo la
          // cabecera (ver el Column interior), como una
          // sola voz de sync fuera de la zona de identidad.
          // 1.48 (F2A-04): fuera el SizedBox.shrink() huérfano
          // que quedaba en el árbol (017-17).
          Expanded(
            child: _errorCargaFicha
                // 1.39 (Argón M2-08): la carga falló — ni
                // esqueleto eterno ni «no encontrado» falso:
                // error con reintento.
                ? EstadoError(
                    titulo: 'No se pudo cargar la ficha',
                    detalle:
                        'La base de datos local no respondió. '
                        'Tus datos no se han perdido: vuelve a '
                        'intentarlo.',
                    onReintentar: _cargar,
                  )
                : c == null && !_cargaLocalTerminada
                    // 1.30 (Oleada D6, UI130-22): la primera
                    // carga de la ficha enseña su esqueleto
                    // (cabecera + tarjetas), no un spinner.
                    ? const SkeletonFicha()
                    : c == null
                        ? _clienteNoEncontrado()
                        : Column(
                        children: [
                          // Cabecera de la ficha (foto, nombre,
                          // estado y la fila Editar/Vender): no
                          // cambia con la pestaña. 1.33
                          // (diseño, hallazgo de campo nº 1 de
                          // Jc): la cabecera se PLIEGA en flujo
                          // al bajar — la tarjeta grande se
                          // sustituye por la barra compacta con
                          // AnimatedSize + fundido, y al volver
                          // arriba se despliega. La cabecera
                          // vive FUERA de las listas: plegar no
                          // mueve el offset de scroll (no hay
                          // bucle) y la lista solo gana el
                          // alto liberado. El umbral y el
                          // estado son los de siempre
                          // (_alMoverScrollFicha).
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                AppEspacio.lg,
                                AppEspacio.lg,
                                AppEspacio.lg,
                                0),
                            child: AnimatedSize(
                              duration:
                                  MediaQuery.of(context)
                                          .disableAnimations
                                      ? Duration.zero
                                      : AppMovimiento.media,
                              curve: AppMovimiento.curvaSuave,
                              alignment: Alignment.topCenter,
                              child: AnimatedSwitcher(
                                duration:
                                    MediaQuery.of(context)
                                            .disableAnimations
                                        ? Duration.zero
                                        : AppMovimiento.media,
                                switchInCurve:
                                    AppMovimiento.curvaSuave,
                                switchOutCurve:
                                    AppMovimiento.curvaSuave,
                                child: _cabeceraCompacta
                                    ? KeyedSubtree(
                                        key: const ValueKey(
                                            'ficha-cabecera-compacta'),
                                        child: _barraCompactaFicha(
                                          nombre: nombre,
                                          esCasa: esCasa,
                                          congelado: pausado,
                                          dias: dias,
                                          colorMarco: colorMarco,
                                          telefonoTexto:
                                              _telefonoEfectivoVisible(
                                                          c) ==
                                                      '—'
                                                  ? null
                                                  : _telefonoEfectivoVisible(
                                                      c),
                                        ),
                                      )
                                    : Column(
                                        key: const ValueKey(
                                            'ficha-cabecera-completa'),
                                        mainAxisSize:
                                            MainAxisSize.min,
                                        children: [
                                          for (var i = 0;
                                              i < itemsCabecera.length;
                                              i++)
                                            itemFicha(
                                                itemsCabecera[i], i),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                          // 1.36 FICHA (136-197/220): la
                          // banda de sync, bajo la cabecera
                          // y sobre las pestañas; su pliegue
                          // honra «Reducir movimiento».
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                AppEspacio.lg,
                                AppEspacio.sm,
                                AppEspacio.lg,
                                0),
                            child: AnimatedSize(
                              duration:
                                  MediaQuery.of(context)
                                          .disableAnimations
                                      ? Duration.zero
                                      : AppMovimiento.media,
                              curve: AppMovimiento.curvaSuave,
                              alignment: Alignment.topCenter,
                              // 1.50 (B2a-06): la banda NO se
                              // pliega con la cabecera cuando la
                              // sync está EN ERROR — el error no
                              // puede quedar escondido tras el
                              // pliegue; el resto de estados
                              // pliega como siempre.
                              child: StreamBuilder<SyncStatus>(
                                stream: SyncEngine
                                    .instance.statusStream,
                                initialData:
                                    SyncEngine.instance.currentStatus,
                                builder: (ctxBanda, snapBanda) {
                                  final enError =
                                      varianteBannerDe(snapBanda.data!) ==
                                          VarianteBanner.error;
                                  if (_cabeceraCompacta && !enError) {
                                    return const SizedBox.shrink(
                                        key: ValueKey(
                                            'ficha-banda-sync-plegada'));
                                  }
                                  return _BandaSyncFicha(
                                      key: const ValueKey(
                                          'ficha-banda-sync'),
                                      onVerificar: _verificarServidor,
                                      verificando: _verificando);
                                },
                              ),
                            ),
                          ),
                          _barraPestanasFicha(),
                          Expanded(
                            child: Stack(
                              children: [
                                IndexedStack(
                                  index: _pestanaFicha,
                                  children: [
                                    for (var t = 0; t < 3; t++)
                                      // 1.36 FICHA (136-205):
                                      // pestaña no visitada =
                                      // hueco vacío en el stack;
                                      // su lista nace en la
                                      // primera apertura.
                                      if (!_pestanasVisitadasFicha
                                          .contains(t))
                                        const SizedBox.shrink()
                                      else
                                      // 1.30 FICHA-07: tirar
                                      // hacia abajo refresca la
                                      // ficha (ver
                                      // _refrescarFicha), ahora
                                      // en cada pestaña.
                                      RefrescoIron(
                                        onRefresh: _refrescarFicha,
                                        child: ListView.builder(
                                          key: PageStorageKey<String>(
                                              'ficha-pestana-$t'),
                                          controller:
                                              controladoresFicha[t],
                                          padding:
                                              const EdgeInsets.all(
                                                  AppEspacio.lg),
                                          // 1.50 (B2a-12): una
                                          // pestaña VISITADA y
                                          // vacía no es un hueco
                                          // blanco: dice que no
                                          // hay nada y ofrece la
                                          // salida a la pestaña 0.
                                          itemCount: porPestana[t]!
                                                  .isEmpty
                                              ? 1
                                              : porPestana[t]!.length,
                                          itemBuilder: (ctx, i) =>
                                              porPestana[t]!.isEmpty
                                                  ? Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          'Nada por aquí todavía.',
                                                          style: AppTexto
                                                              .secundario
                                                              .copyWith(
                                                                  color: AppColores
                                                                      .textoSecundario(ctx)),
                                                        ),
                                                        TextButton(
                                                          onPressed: () =>
                                                              _alCambiarPestanaFicha(
                                                                  0),
                                                          child: const Text(
                                                              'Ir a «Cliente y pagos»'),
                                                        ),
                                                      ],
                                                    )
                                                  : itemFicha(
                                                      porPestana[t]![i],
                                                      i,
                                                      uniforme: true),
                                        ),
                                      ),
                                  ],
                                ),
                                // 1.33: la barra compacta ya
                                // NO se superpone aquí — vive
                                // en flujo en el hueco de la
                                // cabecera (ver el AnimatedSize
                                // del build): al bajar, la
                                // cabecera se pliega y la lista
                                // gana el alto liberado en vez
                                // de quedar tapada por un
                                // overlay (1.28 M4-C3, retirado).
                              ],
                            ),
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  /// 1.28 (M4-C3): la barra compacta de la ficha. Aparece
  /// al bajar más allá de la cabecera (ver
  /// [_alMoverScrollFicha]) con la foto pequeña, el nombre,
  /// el estado con el lenguaje de colores de Listas (el
  /// punto lleva el color del marco de estado) y la acción
  /// principal del momento: Cobrar (o Conciliar/Renovar).
  /// Hasta la 1.33 la barra también ofrecía «Dar acceso»:
  /// fuera por orden de campo de Jc (B-1 de Campo 2) — el
  /// acceso se da en su sección de «App Clientes».
  /// 1.32: la barra de las 3 pestañas de la ficha (Pagos y
  /// Notas · Progreso y Marcas · App Clientes). Sin alturas
  /// fijas: la etiqueta puede crecer a 2 líneas al 200 %.
  Widget _barraPestanasFicha() {
    Widget pestana(int i, String texto, String clave,
        {bool aviso = false}) {
      final activa = _pestanaFicha == i;
      return Expanded(
        // 1.36 H-B1 (136-469): la pestaña se anuncia como
        // pestaña, con su estado de selección.
        child: Semantics(
          button: true,
          selected: activa,
          label: texto,
          child: InkWell(
          key: ValueKey(clave),
          onTap: () => _alCambiarPestanaFicha(i),
          child: AnimatedContainer(
            // 1.36 FICHA (136-221): el subrayado de la
            // pestaña activa se anima al cambiar (duración
            // cero con «Reducir movimiento»).
            duration: MediaQuery.of(context).disableAnimations
                ? Duration.zero
                : AppMovimiento.media,
            curve: AppMovimiento.curvaSuave,
            // 1.32 (integración, RD-2): objetivo táctil de
            // 48 dp — antes la pestaña medía ≈31 dp a escala
            // 1.0 (8 de padding + texto de 12). Es MÍNIMO, no
            // altura fija: al 200 % la etiqueta sigue
            // creciendo a 2 líneas, como manda el comentario
            // de la barra.
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding:
                const EdgeInsets.symmetric(vertical: AppEspacio.sm),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  // 1.33 (diseño): la pestaña activa se
                  // subraya y se lee en la marca (borde
                  // naranja pleno, texto en el naranja
                  // accesible), no en cobalto.
                  color: activa
                      ? AppColores.naranja
                      : Colors.transparent,
                  width: 2.5,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    texto,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: AppTexto.etiqueta.copyWith(
                      fontWeight:
                          activa ? FontWeight.w700 : FontWeight.w500,
                      color: activa
                          ? AppColores.textoNaranja(context)
                          : AppColores.textoSecundario(context),
                    ),
                  ),
                ),
                // 1.50 (B2a-10): punto de aviso por pestaña —
                // lo que espera dentro se anuncia en su
                // puerta, sin abrirla.
                if (aviso) ...[
                  const SizedBox(width: 5),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColores.error,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppEspacio.lg, AppEspacio.sm, AppEspacio.lg, 0),
      child: Row(
        children: [
          pestana(0, 'Cliente y pagos', 'ficha-tab-pagos',
              aviso: _incidencias.isNotEmpty ||
                  _ultimaTransferenciaPorConciliar != null),
          pestana(1, 'Medidas y fotos', 'ficha-tab-progreso',
              aviso: _estadoFoto == 'error'),
          pestana(2, 'App y gestión', 'ficha-tab-app'),
        ],
      ),
    );
  }

  /// La barra compacta de la ficha: foto mini, nombre, el
  /// estado con el punto del color de marco y la acción
  /// principal del momento (ver accionDelMomentoFicha).
  /// 1.33: es la forma PLEGADA de la única cabecera —
  /// sustituye a la tarjeta grande EN FLUJO al cruzar el
  /// umbral de scroll (ver [_alMoverScrollFicha] y el
  /// AnimatedSize del build) y queda anclada arriba; hasta
  /// la 1.32 flotaba como overlay sobre la lista (1.28
  /// M4-C3) y en campo se veía a mitad de pantalla.
  Widget _barraCompactaFicha({
    required String nombre,
    required bool esCasa,
    required bool congelado,
    required int? dias,
    required Color colorMarco,
    // 1.50 (B2a-06): el teléfono también vive en la barra
    // compacta — al plegar la cabecera no se pierde el
    // número del cliente.
    String? telefonoTexto,
  }) {
    // 1.30 (Oleada 10, FICHA-04): la barra ofrece LA
    // acción del momento (función pura
    // accionDelMomentoFicha): conciliar si hay una
    // transferencia por conciliar y quien mira es el
    // dueño, renovar si está vencido, cobrar en el resto.
    // 1.34 Campo 2 (B-1, orden de Jc 2026-11-14): «Dar
    // acceso» SALE de la barra — la tarjeta flotante de
    // acceso molestaba más que ayudaba y la barra queda
    // solo con la acción del momento del dinero/estado.
    // El acceso NO se pierde: vive en su sección de la
    // pestaña «App Clientes» y en el chip «Sin acceso a
    // la app» de «Qué le falta» (mismos toques desde la
    // ficha: pestaña → sección). Por eso aquí se pasa
    // sinAcceso: false a la función pura (que se conserva
    // intacta y probada).
    // 1.36 FICHA (136-195): la barra compacta ya no pinta
    // botón de acción: la ÚNICA acción principal por
    // estado vive en la barra fija inferior (que sigue la
    // acción del momento). Aquí quedan foto, nombre,
    // estado y la voz de sync.
    // 1.41 (G41-FICHA): la barra dice el estado con el
    // vocabulario ÚNICO del sello de la cabecera, en
    // llano — «Al día · N días», «Vence en N día(s)»,
    // «Vence hoy», «Vencido N día(s)», «Congelado»,
    // «Sin pagos», «Cuenta a la Casa» — con
    // singular/plural correctos: la forma plegada ya no
    // escribe el mismo estado de otra forma (FC-11/15).
    // 1.50 (B2a-06): el estado de la barra compacta sale de
    // textoEstadoLlanoFicha() — la MISMA frase que la ficha
    // usa en llano («En congelación», no «Congelado» a
    // secas): una sola forma de decir el estado.
    final textoEstadoBarra = textoEstadoLlanoFicha(
        esCasa: esCasa, pausado: congelado, dias: dias);
    // 1.33: la barra se monta EN FLUJO en el hueco de la
    // cabecera plegada (el AnimatedSize del build la anima
    // al entrar y al salir). Hasta la 1.32 era un overlay
    // Positioned + AnimatedSlide flotando SOBRE la lista:
    // en campo se veía a mitad de pantalla, encima del
    // contenido (innavegable entre cabecera, barra y botón
    // de pago). Ya no flota nada sobre el contenido.
    return Material(
      // 1.50 (B2a-14): elevación 0 — la casa es plana, sin
      // sombras (la barra compacta no flota sobre la lista).
      elevation: 0,
      color: Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(AppRadio.lg),
      clipBehavior: Clip.antiAlias,
      // 1.39 (Argón M2-06, residual): la barra entera es
      // tocable y despliega la cabecera (el icono de sync
      // conserva su toque propio, que gana en su zona).
      child: InkWell(
        onTap: _desplegarCabeceraFicha,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md, vertical: AppEspacio.sm),
          child: Row(
                children: [
                  AvatarCliente(
                    nombre: nombre,
                    foto: _foto,
                    tamano: TamanoAvatar.s,
                  ),
                  const SizedBox(width: AppEspacio.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          nombre,
                          // 1.36 FICHA (136-201): el nombre
                          // no cae a subtítulo al plegar:
                          // conserva rango de título (18),
                          // por encima de un metadato.
                          style: AppTexto.titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: colorMarco,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            // Flexible + elipsis, como el nombre
                            // de encima: un estado largo
                            // («Vencido N días», «Al día · N
                            // días» con N grande) recorta en
                            // vez de desbordar la barra.
                            Flexible(
                              child: Text(textoEstadoBarra,
                                  style: AppTexto.secundario,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ],
                        ),
                        // 1.50 (B2a-06): el teléfono, en la
                        // barra compacta bajo el estado.
                        if (telefonoTexto != null)
                          Padding(
                            padding:
                                const EdgeInsets.only(top: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.phone_rounded,
                                    size: 12,
                                    color: AppColores.textoSecundario(
                                        context)),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(telefonoTexto,
                                      style: AppTexto.metadato.copyWith(
                                          color: AppColores
                                              .textoSecundario(context)),
                                      maxLines: 1,
                                      overflow:
                                          TextOverflow.ellipsis),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  // 1.35 (CAMPO-1, corrección de la
                  // reconciliación): con la cabecera
                  // compacta la banda de sync está plegada
                  // (ver el AnimatedSize del build); su
                  // toque vive aquí — un icono con el color
                  // y la forma del estado, SOLO si el estado
                  // tiene algo que decir (al día no ocupa
                  // sitio), que dispara el mismo ciclo que
                  // tocar la banda. El detalle completo del
                  // error vuelve al desplegar la cabecera.
                  // 136-204: la reserva viva no desaparece
                  // al plegar: su marcador queda en la
                  // barra compacta.
                  if (_reservaViva != null)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Icon(Icons.bookmark_rounded,
                          size: 18, color: AppColores.naranja),
                    ),
                  StreamBuilder<SyncStatus>(
                    stream: SyncEngine.instance.statusStream,
                    initialData:
                        SyncEngine.instance.currentStatus,
                    builder: (ctx, snap) {
                      final s = snap.data!;
                      final variante = varianteBannerDe(s);
                      if (nivelBannerDe(variante) ==
                          NivelBanner.ninguno) {
                        return const SizedBox.shrink();
                      }
                      return IconButton(
                        key: const ValueKey('ficha-compacta-sync'),
                        // E3 (C5-01): en error, el toque ya
                        // no dispara un reintento a ciegas:
                        // abre una hoja sin desplegar la
                        // cabecera. 1.38 (G10) la hoja traía
                        // la banda; ARGON-RESTO-A (A3) la
                        // hoja trae el DETALLE del error
                        // (mensaje y «Qué hacer:») con
                        // «Reintentar» y «Ver qué quedó»
                        // (RepararSyncScreen) directos. El
                        // resto de variantes conserva el
                        // toque = sincronizar.
                        tooltip: variante == VarianteBanner.error
                            ? 'Ver el error de sincronización'
                            : 'Sincronizar ahora',
                        icon: Icon(
                          switch (variante) {
                            VarianteBanner.error =>
                              Icons.sync_problem_rounded,
                            VarianteBanner.enviando ||
                            VarianteBanner.fotos =>
                              Icons.sync_rounded,
                            VarianteBanner.descargando ||
                            VarianteBanner.novedades =>
                              Icons.cloud_download_rounded,
                            VarianteBanner.pendientes =>
                              Icons.schedule_rounded,
                            VarianteBanner.sinConexion ||
                            VarianteBanner.sinSincronizar =>
                              Icons.cloud_off_rounded,
                            VarianteBanner.sinVerificar =>
                              Icons.help_outline_rounded,
                            VarianteBanner.alDia =>
                              Icons.check_circle_outline_rounded,
                          },
                          color: colorEstadoBanner(variante),
                          size: 20,
                        ),
                        onPressed: variante == VarianteBanner.error
                            // 1.36 FICHA (136-223): hoja de
                            // la casa con título, no la hoja
                            // artesanal sin título.
                            // ARGON-RESTO-A (A3): la hoja ya
                            // no trae la tira otra vez (con
                            // G10 la banda ES la tira: era un
                            // doble salto hasta el detalle);
                            // trae el DETALLE del error y sus
                            // dos salidas directas.
                            ? () => showHojaIron<void>(
                                  ctx,
                                  titulo:
                                      'Error de sincronización',
                                  icono: Icons.sync_problem_rounded,
                                  cuerpo: const _HojaErrorSyncFicha(),
                                )
                            : () => SyncEngine.instance
                                .run()
                                .then((_) {}),
                      );
                    },
                  ),
                  // 1.50 (B2a-06): si la foto quedó en error,
                  // su REINTENTO también vive en la barra
                  // compacta — al plegar la cabecera, el aviso
                  // de la foto (y su salida) no desaparecen.
                  if (_estadoFoto == 'error')
                    IconButton(
                      key: const ValueKey('ficha-compacta-foto'),
                      tooltip: 'Reintentar foto',
                      icon: const Icon(
                          Icons.photo_camera_rounded,
                          size: 20,
                          color: AppColores.error),
                      onPressed: _reintentarFoto,
                    ),
                  // 1.34 (DIS-06): el botón cede espacio
                  // (Flexible + etiqueta recortable) en vez
                  // de desbordar la barra: con la escala de
                  // fuente a 1.3 su ancho intrínseco sumaba
                  // de más a 420 dp y el RenderFlex
                  // reventaba. A escala normal sobra sitio
                  // y nada cambia. (El segundo botón que
                  // aquí vivía era «Dar acceso»: fuera por
                  // B-1, ver la nota de la acción del
                  // momento.)
                  // 136-195: sin segunda acción primaria
                  // (vive en la barra fija inferior).
                ],
          ),
        ),
      ),
    );
  }


  /// 1.28 (ítem fijo «ficha perezosa»): las secciones de la
  /// ficha, VERBATIM de la lista histórica — lo único que
  /// cambia es CÓMO se construye la lista (ver _itemsFicha),
  /// no el contenido ni el orden. Los enriquecimientos que
  /// antes hacían setState de pantalla (Plus, Acceso App)
  /// ahora son widgets con estado propio dentro de la lista.
  // 1.49 (A6a-15): el parámetro congelado SALE de esta
  // firma (y de la de _itemsFicha, que solo lo reenviaba):
  // dentro nunca se leyó — la cabecera recibe pausado y la
  // tarjeta de acciones deriva el estado de _c.
  List<Widget> _seccionesCrudas(
    BuildContext context, {
    required Map<String, dynamic> c,
    required bool esCasa,
    required bool pausado,
    required bool vencido,
    required int? dias,
    required Color colorMarco,
    required String nombre,
    required bool protegido,
  }) {
    // 1.50 (B2a-11): el resumen del Panel del dueño se
    // compone del estado REAL del cliente.
    final marcasPanel = <String>[
      if (esCasa) 'Casa activa',
      if (protegido) 'Cliente protegido',
      if (_regaloAnio != null) 'Regalo del año dado',
    ];
    final resumenPanelDueno = marcasPanel.isEmpty
        ? 'Regalos · Casa · Permisos'
        : marcasPanel.join(' · ');
    return [
                      // 1.36 H-C1 (136-467): la cabecera ya
                      // NO lleva FadeEntrada propio — entra
                      // con EntradaSeccionFicha como las
                      // demás secciones (era doble animación).
                      CabeceraFicha(
                        nombre: nombre,
                        foto: _foto,
                        colorMarco: colorMarco,
                        esCasa: esCasa,
                        dias: dias,
                        // Yunque de cambios 1.31 (M1): la
                        // cabecera recibe la fusión `pausado`
                        // (congelado viejo O pausa nueva en
                        // curso), no solo el congelado viejo:
                        // con la pausa nueva, la insignia caía
                        // a «VENCIDO N DÍAS» sobre el anillo
                        // azul de pausa de la misma ficha.
                        congelado: pausado,
                        heroTag: widget.origenHero == null
                            ? null
                            : tagHeroCliente(
                                widget.origenHero!, widget.clienteId),
                        onFotoTap: _foto != null
                            ? () => _verFotoGrande()
                            : null,
                        onCambiarFoto: _cambiarFoto,
                        // 1.41 (G41-FICHA): el estado de
                        // confirmación de la foto SALE de la
                        // cabecera (ya no es un chip sobre el
                        // avatar): vive en el marco, como
                        // AvisoFotoFicha bajo la cabecera
                        // (ver la pieza siguiente de la
                        // lista).
                        // 1.25 T117 (F1-47): la cabecera
                        // enseña el candado si el rol no
                        // puede editar fichas (el dueño
                        // siempre puede).
                        puedeCambiarFoto: AuthService().isOwner ||
                            PermisosEntrenador().canEditarFichas,
                        // 1.34 (G-1): señal de apertura del
                        // flujo de foto (guarda tomada = botón
                        // deshabilitado con indicador).
                        fotoOcupada: _fotoDialogoEnCurso,
                        // 1.25 T53: el anillo del avatar ES
                        // el progreso del período (absorbe
                        // la barra del mes).
                        fraccionPeriodo: esCasa
                            ? null
                            : progresoPeriodoFicha(
                                fechaInicioRaw: _ultimoPagoReal ==
                                        null
                                    ? null
                                    : '${_ultimoPagoReal!['fecha'] ?? ''}',
                                // 20×20 T2 · S03-59: el anillo
                                // lee el «pagado hasta» de la
                                // MISMA fuente local que la
                                // línea de texto (el `c` de la
                                // cabecera), no de `_c` por
                                // su cuenta: una sola fuente,
                                // sin contradicción posible.
                                pagadoHastaRaw:
                                    '${c['pagado_hasta'] ?? ''}',
                              )?.frac,
                        periodoPausado: pausado,
                        // 1.35 (UX-04): la tira de datos
                        // clave de la credencial — el mismo
                        // «pagado hasta» que la Membresía
                        // enseña debajo (fmtFecha; la Casa
                        // no vence).
                        pagadoHastaTexto: esCasa
                            ? 'Sin vencimiento'
                            : fmtFecha(
                                c['pagado_hasta'] as String?),
                        // 136-191: el contacto sube a la
                        // cabecera cuando hay teléfono.
                        // 1.41 (G41-FICHA): es el ANCLA derecha
                        // del piso operativo — el número
                        // visible (los 8 dígitos locales; si
                        // la forma local no existe, los
                        // dígitos wa) y su destino verdadero
                        // (matiz M2): WhatsApp si el número
                        // vale para wa.me (la misma vara de
                        // siempre, ≥10 dígitos); si no,
                        // «Teléfono» y el toque llama.
                        telefonoTexto: _telefonoEfectivoWa(c).isEmpty
                            ? null
                            : _telefonoEfectivoVisible(c) != '—'
                                ? _telefonoEfectivoVisible(c)
                                : _telefonoEfectivoWa(c),
                        telefonoEsWa:
                            _telefonoEfectivoWa(c).length >= 10,
                        onTelefonoTap: _telefonoEfectivoWa(c).isEmpty
                            ? null
                            : _telefonoEfectivoWa(c).length >= 10
                                ? _abrirWhatsAppTelefono
                                : _llamarTelefonoFicha,
                        // 1.41 (G41-FICHA): la micro-etiqueta
                        // MENOR de la fila de sellos (la
                        // condición sale del carnet, la misma
                        // fuente de la tarifa de menores).
                        esMenor: esMenor(c['carnet']?.toString()),
                        ),
                      // 1.41 (G41-FICHA): el estado de la foto,
                      // en el marco y bajo la cabecera — en
                      // curso, una línea discreta; en error,
                      // el aviso compacto de 48 dp con su
                      // reintento (AvisoFotoFicha). Sin foto
                      // pendiente de confirmar, no nace.
                      if (_estadoFoto != null) ...[
                        const SizedBox(height: AppEspacio.sm),
                        AvisoFotoFicha(
                          estado: _estadoFoto!,
                          onReintentar: _estadoFoto == 'error'
                              ? _reintentarFoto
                              : null,
                        ),
                      ],
                      // E3-F (F-A §1.4): la cabecera pierde
                      // la fila Editar | Vender — comía
                      // ~48 dp fijos en las 3 pestañas.
                      // Editar sube a ICONO del AppBar
                      // (junto a «Verificar con servidor»)
                      // y Vender baja a botón secundario
                      // compacto al pie del bloque de
                      // información. La cabecera fija
                      // adelgaza a identidad + tira.
                      const SizedBox(height: AppEspacio.sm),
                      // 1.34 Campo 2 (B-1): fin de la
                      // cabecera fija — ver
                      // _FinCabeceraFicha.
                      const _FinCabeceraFicha(),
                      // 1.50 (B2a-04): la fila de ACCIONES
                      // DIARIAS abre el contenido: Vender y
                      // Avisar (o Añadir teléfono si no hay
                      // número) arriba, juntos — Vender deja
                      // de ser un botón aislado tras
                      // Información y Avisar deja de ser un
                      // TextButton perdido al final.
                      Row(
                        children: [
                          Expanded(
                            child: BotonSecundario(
                              texto: 'Vender',
                              icono: Icons.bolt_rounded,
                              onPressed: _venderDesdeFicha,
                            ),
                          ),
                          const SizedBox(width: AppEspacio.sm),
                          Expanded(
                            child: _telefonoEfectivoWa(c).isNotEmpty
                                ? BotonSecundario(
                                    texto: 'Avisar por WhatsApp',
                                    icono: Icons.chat_rounded,
                                    // Vencido o por vencer: el
                                    // aviso con el mensaje de la
                                    // bandeja de siempre; en
                                    // otro caso, abrir el chat.
                                    onPressed: (!esCasa &&
                                            !pausado &&
                                            (vencido ||
                                                (dias != null &&
                                                    dias <= 3)))
                                        ? _avisarVencimientoWhatsApp
                                        : _abrirWhatsAppTelefono,
                                  )
                                : BotonSecundario(
                                    texto: 'Añadir teléfono',
                                    icono: Icons.phone_rounded,
                                    onPressed: _editar,
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppEspacio.md),
                      // 1.36 FICHA (136-204): cumpleaños
                      // y reserva viva viven en la LISTA de
                      // la pestaña 0 (abren su contenido), no
                      // en el bloque fijo: ya no comen el
                      // alto útil de todas las pestañas. La
                      // reserva conserva su señal en la
                      // barra compacta (icono de marcador).
                      // Bloque 1: cumpleaños destacado cuando toca
                      // (fecha de nacimiento desde el carnet, misma
                      // fuente que la edad: fechaNacDeCarnet).
                      if (_esCumpleHoy(c))
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          child: Center(
                            // 1.50 (B2a-05): el banner de
                            // cumpleaños es TOCABLE — lleva al
                            // mismo _regalarMes() del Panel del
                            // dueño (que ya distingue regalo
                            // aplicado → WhatsApp).
                            child: InkWell(
                              onTap: _regalarMes,
                              borderRadius: BorderRadius.circular(
                                  AppRadio.circular),
                              child: Container(
                              padding:
                                  const EdgeInsets.symmetric(
                                      horizontal: AppEspacio.md,
                                      vertical: 5),
                              decoration: BoxDecoration(
                                // 1.50 (B2a-14): el cumpleaños es
                                // CELEBRACIÓN (éxito), no naranja
                                // de marca ni dorado de logro —
                                // el oro queda para logro/dato
                                // (F2S-01: un significado por color).
                                color: AppColores.exito
                                    .withValues(alpha: 0.12),
                                borderRadius:
                                    BorderRadius.circular(AppRadio.circular),
                                border: Border.all(
                                    color: AppColores.exito),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('🎂',
                                      style: AppTexto.cuerpo),
                                  SizedBox(width: 8),
                                  // 20×20 T4 · S03-64: el banner
                                  // EJECUTA regalar el mes y no
                                  // lo decía: ahora el rótulo
                                  // lleva su verbo y el chevron
                                  // su señal de acción.
                                  Text('¡Cumpleaños hoy! · Regalar mes',
                                      // 1.50 (B2a-14): texto en el
                                      // verde de celebración resuelto
                                      // por brillo (exitoTexto).
                                      style: AppTexto.etiqueta.copyWith(color: AppColores
                                              .exitoTexto(context), fontWeight: FontWeight.w700)),
                                  SizedBox(width: 4),
                                  Icon(Icons.chevron_right_rounded,
                                      size: 16,
                                      color: AppColores.exitoTexto(context)),
                                ],
                              ),
                            ),
                            ),
                          ),
                        ),
                      // 20×20 T3 · S03-14: la reserva no
                      // se pudo comprobar — se dice, en
                      // vez de pintar su ausencia como un
                      // «no hay reserva» verificado.
                      if (_reservaDesconocida)
                        const Padding(
                          padding: EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          child: Text(
                            'La reserva de este cliente no '
                            'se pudo comprobar en esta carga.',
                            style: AppTexto.secundario,
                          ),
                        ),
                      // 1.32 (Oleada 2, Fase 3 — Momento
                      // 2C): el cliente tiene una reserva
                      // viva — aviso en cabecera con el
                      // vencimiento y atajo a la bandeja
                      // para entregarla. Se calcula en
                      // _cargar desde el espejo local, con
                      // la guarda de vista protegida.
                      if (_reservaViva != null)
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          child: Material(
                            color: AppColores.naranja
                                .withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(
                                AppRadio.md),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(
                                  AppRadio.md),
                              onTap: () async {
                                await Navigator.of(context).push(
                                  // 1.36 FICHA (136-222):
                                  // ruta de la casa (220 ms).
                                  RutaIron<void>(
                                    builder: (_) =>
                                        const ReservasScreen(),
                                  ),
                                );
                                if (mounted) _cargar();
                              },
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(
                                        horizontal: AppEspacio.md,
                                        vertical: 10),
                                decoration: BoxDecoration(
                                  borderRadius:
                                      BorderRadius.circular(
                                          AppRadio.md),
                                  border: Border.all(
                                      color: AppColores.naranja
                                          .withValues(
                                              alpha: 0.55)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                        Icons.bookmark_rounded,
                                        size: 20,
                                        color:
                                            AppColores.naranja),
                                    const SizedBox(
                                        width: AppEspacio.sm),
                                    Expanded(
                                      child: Text(
                                        textoAvisoReservaViva(
                                            _reservaViva!,
                                            ahoraUtcReal()),
                                        style: AppTexto.cuerpo
                                            .copyWith(
                                                fontWeight:
                                                    FontWeight
                                                        .w600),
                                      ),
                                    ),
                                    const Icon(
                                        Icons
                                            .chevron_right_rounded,
                                        size: 20),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      // 1.39 (CAMPO 15:07): la tarjeta Membresía
                      // ya NO abre la pestaña: baja tras
                      // «Información personal» (su bloque va allí
                      // con su comentario). Lo que la cabecera ya
                      // afirma (vencido / pagado hasta) salió de
                      // la tarjeta (la línea de período) y sus
                      // acciones viven sobre el Historial.
                      // E3-F (F-A §1.4): si hay incidencias,
                      // su AVISO sube aquí, como fila ámbar
                      // bajo la cabecera — es riesgo vivo, no
                      // fondo de pestaña. El detalle sigue en
                      // su tarjeta de «Cliente y pagos», tras el
                      // Historial; la fila desplaza hasta él.
                      if (_incidencias.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: AppEspacio.sm),
                          child: Material(
                            color: AppColores.alerta
                                .withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(
                                AppRadio.md),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(
                                  AppRadio.md),
                              onTap: () => _desplazarASeccion(
                                  _claveSeccionIncidencias,
                                  pestana: 0),
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(
                                        horizontal: AppEspacio.md,
                                        vertical: 10),
                                decoration: BoxDecoration(
                                  borderRadius:
                                      BorderRadius.circular(
                                          AppRadio.md),
                                  border: Border.all(
                                      color: AppColores.alerta
                                          .withValues(
                                              alpha: 0.55)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                        Icons.warning_amber_rounded,
                                        size: 20,
                                        color:
                                            AppColores.alerta),
                                    const SizedBox(
                                        width: AppEspacio.sm),
                                    Expanded(
                                      child: Text(
                                        _incidencias.length == 1
                                            ? 'Tiene 1 incidencia registrada'
                                            : 'Tiene ${_incidencias.length} incidencias registradas',
                                        style: AppTexto.cuerpo
                                            .copyWith(
                                                fontWeight:
                                                    FontWeight
                                                        .w600),
                                      ),
                                    ),
                                    const Icon(
                                        Icons
                                            .chevron_right_rounded,
                                        size: 20),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      // E3-F (F-A · «El cliente primero»,
                      // REDISENO_FICHA_TARJETAS §1.4): el
                      // BLOQUE DE INFORMACIÓN — UNA tarjeta
                      // DESPLEGADA que funde la antigua
                      // «Información personal» (plegada tras
                      // el Historial desde la 1.38/G13) y la
                      // «Mensualidad», en orden de lectura:
                      // (b) último pago y tipo, tarifa
                      // especial y detalle de Casa si
                      // aplican, Plus residual e inscripción;
                      // (c) carnet, edad/cumpleaños, sexo,
                      // inscrito por; (d) notas — solo si
                      // hay nota: sin nota la fila no existe
                      // (la edición vive en el icono Editar
                      // de la cabecera). 1.41 (G41-FICHA):
                      // el antiguo (a) — estado en llano,
                      // pagado hasta, barra del período y la
                      // fila del teléfono — sale entero: la
                      // tarjeta conserva solo lo que no vive
                      // en la cabecera. La transferencia
                      // por conciliar conserva su aviso
                      // ARRIBA del bloque: es dinero en el
                      // aire y manda.
                            // 1.30 (Oleada 10, FICHA-11): la
                            // última transferencia por
                            // conciliar se anuncia ARRIBA en
                            // la tarjeta, con su botón:
                            // comprobarla sin bajar al
                            // historial a cazar la fila con
                            // el ⋮ (el caso Emisley se
                            // habría resuelto en dos
                            // toques). Solo el dueño: el
                            // servidor exige dueño para
                            // marcar la conciliación.
                            if (AuthService().isOwner &&
                                _ultimaTransferenciaPorConciliar !=
                                    null) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(
                                    AppEspacio.md),
                                decoration: BoxDecoration(
                                  color: AppColores.alerta
                                      .withValues(alpha: 0.10),
                                  borderRadius:
                                      BorderRadius.circular(
                                          AppRadio.md),
                                  border: Border.all(
                                      color: AppColores.alerta
                                          .withValues(
                                              alpha: 0.4)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                        Icons.fact_check_rounded,
                                        size: 20,
                                        color:
                                            AppColores.alerta),
                                    const SizedBox(
                                        width: AppEspacio.sm),
                                    Expanded(
                                      child: Text(
                                        'La transferencia del '
                                        '${fmtFecha(_ultimaTransferenciaPorConciliar!['fecha'] as String?)} '
                                        'está '
                                        '${etiquetaConciliacion(estadoConciliacion(_ultimaTransferenciaPorConciliar!)).toLowerCase()}.',
                                        style:
                                            AppTexto.secundario,
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          _conciliarDesdeHistorial(
                                              _ultimaTransferenciaPorConciliar!),
                                      child: const Text(
                                          'Comprobar ahora'),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(
                                  height: AppEspacio.sm),
                            ],
                      const SizedBox(height: AppEspacio.md),
                      // 1.50 (B2a-01): el aviso de
                      // conciliación SALE de la tarjeta (va
                      // justo encima, como bloque propio) y
                      // la Información pasa a PLEGABLE
                      // cerrada por defecto: la ficha abre en
                      // lo accionable; el detalle queda a un
                      // toque con su estado en el resumen.
                      _TarjetaPlegableFicha(
                        key: const PageStorageKey<String>(
                            'ficha-plegable-info'),
                        icono: Icons.person_rounded,
                        titulo: 'Información del cliente',
                        resumen: textoEstadoLlanoFicha(
                            esCasa: esCasa,
                            pausado: pausado,
                            dias: dias),
                        pestana: 0,
                        hijo: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 1.41 (G41-FICHA): el antiguo
                            // apartado (a) — la fila «Estado»
                            // en llano, la fila «Pagado hasta»
                            // y la BarraMesFicha de 8 dp —
                            // MUERE entero: eran la segunda y
                            // tercera vez que la ficha decía
                            // el estado, los días, la fecha y
                            // el progreso del período (FC-11).
                            // Todo eso vive UNA vez, en la
                            // cabecera (sello único + ancla de
                            // vigencia + barra de 4 dp). Esta
                            // tarjeta conserva solo lo que no
                            // vive en la cabecera.
                            // (b) La cuenta: último pago,
                            // tipo, tarifa, Casa, Plus,
                            // inscripción.
                            // 1.25 T117 (F1-44): el porqué de
                            // la Casa no se pierde de vista —
                            // el espejo ya trae motivo, fecha
                            // y autor desde que se otorgó.
                            if (esCasa && _textoDetalleCasa(c) != null)
                              FilaInfoFicha(icono: Icons.home_rounded, etiqueta: 'Casa', valor: _textoDetalleCasa(c)!),
                            // 1.48 (F2A-04): sin pago no hay
                            // filas «Último pago»/«Tipo» con
                            // guion — se suprimen como las
                            // vecinas sin dato (017-03).
                            if (_ultimoPagoReal != null) ...[
                              // 1.50 (B2a-08): «Último pago» dice
                              // fecha, MONTO y método — la fecha
                              // sola no bastaba en mostrador.
                              FilaInfoFicha(icono: Icons.payments_rounded, etiqueta: 'Último pago', valor: '${fmtFecha(_ultimoPagoReal!['fecha'] as String?)} · ${fmtMonto(_ultimoPagoReal!['monto'])} CUP · ${etiquetaMetodoPagoFicha(_ultimoPagoReal!['metodo'])}'),
                              FilaInfoFicha(icono: Icons.repeat_rounded, etiqueta: 'Tipo', valor: etiquetaPeriodo(_ultimoPagoReal!)),
                            ],
                            // v1.10.0 (Bloque 2, D6): la entidad
                            // manda. Legacy solo si NO existe ningún
                            // registro en tarifa_especial (ajuste 3:
                            // si existe aunque sea inactivo, la
                            // legacy se ignora para siempre).
                            if (_textoTarifaEspecial(c) != null)
                              FilaInfoFicha(icono: Icons.local_offer_rounded, etiqueta: 'Tarifa especial', valor: _textoTarifaEspecial(c)!),
                            // 17/25: Plus residual del convertido
                            // (solo dueño; sin Plus no hay fila).
                            // 17/25 + 1.28 (ítem fijo): la fila
                            // Plus es un widget con estado
                            // propio (FilaPlusResidualFicha):
                            // consulta el residual y se repinta
                            // sola, sin reconstruir la ficha.
                            if (AuthService().isOwner)
                              FilaPlusResidualFicha(
                                  clienteId: widget.clienteId),
                            // 1.48 (F2A-04): sin fecha de
                            // inscripción no se pinta la fila
                            // con guion (017-03).
                            if ('${c['fecha_inscripcion'] ?? ''}'
                                .trim()
                                .isNotEmpty)
                              FilaInfoFicha(icono: Icons.date_range_rounded, etiqueta: 'Inscripción', valor: fmtFecha(c[
                                          'fecha_inscripcion']
                                      as String?)),
                            // (c) La persona: carnet, edad,
                            // cumpleaños, sexo, inscrito por.
                            // 1.41 (G41-FICHA): la fila
                            // «Teléfono» MUERE aquí — el
                            // teléfono vive una sola vez, en
                            // el ancla tocable de la cabecera
                            // (antes: tira no tocable +
                            // esta fila tocable, FC-11).
                            // 1.48 (F2A-04): sin carnet, sin
                            // fila con guion (017-03).
                            if ('${c['carnet'] ?? ''}'.trim().isNotEmpty)
                              FilaInfoFicha(icono: Icons.badge_rounded, etiqueta: 'Carnet', valor: '${c['carnet']}'),
                            // 1.50 (B2a-08): Edad y Cumpleaños
                            // se FUSIONAN en una fila cuando
                            // ambos existen (son el mismo dato
                            // de la persona, del mismo carnet).
                            if (edadDeCarnet(
                                        '${c['carnet'] ?? ''}') !=
                                    null &&
                                _textoCumple(c) != null)
                              FilaInfoFicha(icono: Icons.cake_rounded, etiqueta: 'Edad', valor: '${edadDeCarnet('${c['carnet']}')} años · Cumpleaños ${_textoCumple(c)}')
                            else if (edadDeCarnet(
                                    '${c['carnet'] ?? ''}') !=
                                null)
                              FilaInfoFicha(icono: Icons.cake_rounded, etiqueta: 'Edad', valor: '${edadDeCarnet('${c['carnet']}')} años'),
                            // 1.25 T117 (F1-44): el día del
                            // cumpleaños visible todo el año
                            // (antes solo salía la edad; la
                            // fecha solo se infería el día
                            // exacto por el banner).
                            if (edadDeCarnet(
                                        '${c['carnet'] ?? ''}') ==
                                    null &&
                                _textoCumple(c) != null)
                              FilaInfoFicha(icono: Icons.celebration_rounded, etiqueta: 'Cumpleaños', valor: _textoCumple(c)!),
                            // 1.48 (F2A-04): sexo sin dato no
                            // pinta su fila con guion (017-03).
                            if ('${c['sexo'] ?? ''}'.trim().isNotEmpty)
                              FilaInfoFicha(icono: Icons.person_rounded, etiqueta: 'Sexo', valor: etiquetaSexoFicha(c['sexo'])),
                            // 1.50 (B2a-08): «Inscrito por» en
                            // «—» no se pinta (cero filas en
                            // cero): sin autor conocido, la fila
                            // no existe.
                            if (_textoInscritoPor(c[
                                    'registrado_por_nombre']
                                as String?) !=
                                '—')
                              FilaInfoFicha(
                                  icono: Icons.person_add_rounded,
                                  etiqueta: 'Inscrito por',
                                  esUltima:
                                      (c['notas'] as String?)
                                              ?.isNotEmpty !=
                                          true,
                                  valor: _textoInscritoPor(c[
                                          'registrado_por_nombre']
                                      as String?)),
                          ],
                        ),
                      ),
                            // (d) Notas — 1.50 (B2a-09): la fila
                            // EXISTE siempre y es accionable:
                            // sin nota, «Añadir nota» (antes
                            // _editarNotas era inalcanzable para
                            // la primera nota); con nota, el
                            // texto va a ANCHO COMPLETO a la
                            // izquierda, con su icono de edición.
                            InkWell(
                              onTap: _editarNotas,
                              borderRadius:
                                  BorderRadius.circular(AppRadio.sm),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                    minHeight: 48),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: AppEspacio.sm),
                                  child: (c['notas'] as String?)
                                              ?.isNotEmpty ==
                                          true
                                      ? Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Icon(Icons.note_rounded,
                                                    color: AppColores
                                                        .textoSecundario(
                                                            context),
                                                    size: 20),
                                                const SizedBox(
                                                    width: AppEspacio.md),
                                                const Expanded(
                                                    child: Text('Notas',
                                                        style: AppTexto
                                                            .cuerpo)),
                                                Icon(Icons.edit_rounded,
                                                    size: 18,
                                                    color: AppColores
                                                        .textoSecundario(
                                                            context)),
                                              ],
                                            ),
                                            const SizedBox(
                                                height: AppEspacio.xs),
                                            Padding(
                                              padding: const EdgeInsets
                                                  .only(left: 36),
                                              child: Text(
                                                '${c['notas']}',
                                                textAlign: TextAlign.left,
                                                style: AppTexto.cuerpo
                                                    .copyWith(
                                                        fontWeight:
                                                            FontWeight.w600),
                                              ),
                                            ),
                                          ],
                                        )
                                      : Row(
                                          children: [
                                            Icon(Icons.add_rounded,
                                                color: AppColores
                                                    .textoSecundario(
                                                        context),
                                                size: 20),
                                            const SizedBox(
                                                width: AppEspacio.md),
                                            const Expanded(
                                                child: Text('Añadir nota',
                                                    style:
                                                        AppTexto.cuerpo)),
                                          ],
                                        ),
                                ),
                              ),
                            ),
                      const SizedBox(height: AppEspacio.md),
                      // 1.50 (B2a-04): el «Vender» al pie de
                      // Información y el «Avisar» suelto de aquí
                      // MURIERON: ambos viven en la fila de
                      // acciones diarias que abre el contenido
                      // (tras _FinCabeceraFicha).
                      // 1.36 FICHA (136-193): tras Membresía suben
                      // los PENDIENTES («Qué le falta»).
                      // 1.38 (G13): el HISTORIAL va tras los
                      // pendientes — es la consulta diaria de
                      // pagos y ventas — y los datos personales
                      // bajan PLEGADOS tras él, con la
                      // estadística de por vida (Resumen 360)
                      // después: lo diario primero y grande,
                      // lo ocasional tras su puerta.
                      // 1.28 (M4-B4): «qué le falta» a este
                      // cliente, accionable, bajo la cabecera.
                      // Sin pendientes, la sección no ocupa
                      // espacio (se decide dentro del widget,
                      // que además verifica el acceso por su
                      // cuenta sin afirmar lo no verificado).
                      SeccionQueFaltaFicha(
                        clienteId: widget.clienteId,
                        // 1.29 (FB-04): foto VERIFICADA (criterio
                        // completo), no solo el archivo en memoria.
                        tieneFoto: _tieneFotoVerificado,
                        telefonoValido:
                            _telefonoEfectivoWa(c).isNotEmpty,
                        ultimaMedicionEn: _ultimaMedicionFecha,
                        puedeGestionarAcceso:
                            AuthService().isOwner ||
                                PermisosEntrenador().canGeneratePin,
                        onFoto: _cambiarFoto,
                        onTelefono: () => _editar(),
                        onAcceso: () => _irASeccionAcceso(),
                        // 1.30 (Oleada 10, FICHA-12): el
                        // pendiente «sin medición» ya NO
                        // abre Progreso: desplaza a la
                        // tarjeta de medidas de la propia
                        // ficha, donde la medición se
                        // registra. Progreso queda con
                        // una sola puerta (la última
                        // medida).
                        onMedicion: () => _desplazarASeccion(
                            _claveSeccionMedidas,
                            pestana: 1),
                      ),
                      // Bloque 1: línea de tiempo única (pagos +
                      // ventas de suplementos y servicios) con
                      // filtros. Absorbe las 3 tarjetas sueltas
                      // anteriores (C4 fuera: no más tarjetas
                      // sueltas de historial).
                      // 1.38 (G13): el Historial SUBE a este
                      // sitio (hasta la 1.37.1 vivía bajo
                      // Información personal, la foto personal
                      // y el Resumen 360: la consulta diaria
                      // quedaba enterrada bajo ~500 dp de
                      // consulta ocasional).
                      TarjetaHistorialFicha(
                        entradas: _entradasCache,
                        filtro: _filtroHistorial,
                        onFiltro: (v) {
                          if (mounted) {
                            setState(() => _filtroHistorial = v);
                          }
                        },
                        serviciosHist: _serviciosHist,
                        clienteId: widget.clienteId,
                        esAdmin: AuthService().isAdmin,
                        esOwner: AuthService().isOwner,
                        onReenviarRecibo: _reenviarRecibo,
                        onVerComprobante: _verComprobante,
                        onCorregirPago: _corregirPago,
                        onConciliar: _conciliarDesdeHistorial,
                        // 1.29 (FB-03): pie con «Ver pagos
                        // anteriores» mientras el historial
                        // enseñe la muestra reciente.
                        onVerAnteriores: _historialCompleto
                            ? null
                            : _verHistorialCompleto,
                        // 1.41 (G41-FICHA): los agregados de
                        // por vida viven DENTRO de la tarjeta
                        // como líneas con alcance declarado
                        // (la banda Resumen360Ficha muere).
                        lineasHistorico: _lineasHistoricoFicha(),
                      ),
                      // (El Historial subió tras «Qué le
                      // falta» — 1.38, G13: ver su bloque.)
                      const SizedBox(
                          height: AppEspacio.md),
                      // 1.32 (Oleada 2 F1, desviación 2 de
                      // Argón): la galería de Fotos de
                      // Progreso (G-23) ya no viaja aquí: es
                      // sección propia tras las medidas, en
                      // la pestaña «Progreso y Marcas». La
                      // foto personal se queda con
                      // Información personal.
                      const SizedBox(
                          height: AppEspacio.md),
                      // v1.13.0 (D4): medidas del entrenador (filas
                      // inmutables, op registrar_medicion_cliente).
                      // 1.28 (M4-B3): dato inicial = la lectura
                      // que _cargar ya hizo (sin segundo escaneo
                      // del espejo por apertura).
                      TarjetaMedidas(
                        // 1.30 (Oleada 10, FICHA-12): llave
                        // para que el pendiente «sin
                        // medición» desplace hasta aquí.
                        key: _claveSeccionMedidas,
                        clienteId: widget.clienteId,
                        medidasIniciales: _medicionesFicha,
                        // 1.39 (Argón M2-14): al registrar
                        // una medida, la ficha recarga (el
                        // chip de «Qué le falta» y las
                        // mediciones iniciales son estado
                        // suyo).
                        onMedidaRegistrada: () {
                          if (mounted) _cargar();
                        },
                        // E3-F (F-A §1.4): la puerta a
                        // Progreso es el pie de esta
                        // tarjeta («Ver progreso
                        // completo ›»).
                        onVerProgreso: _abrirProgreso,
                      ),
                      const SizedBox(
                          height: AppEspacio.md),
                      // 1.27 (Fotos en la nube, Pieza G) +
                      // 1.32 (Oleada 2 F1, desviación 2 de
                      // Argón): la galería de fotos de
                      // progreso que el cliente guardó en la
                      // nube, como sección de «Progreso y
                      // Marcas» (tras las medidas). Solo
                      // dueño, igual que en su sitio anterior:
                      // con otro rol el widget ni se
                      // construye ni se llama su RPC. Sin
                      // fotos, el widget no ocupa espacio.
                      // 1.36 FICHA (136-212): sin separador
                      // tras la galería — el SizedBox de
                      // 12 dp quedaba huérfano cuando la
                      // galería se resolvía a cero fotos.
                      if (AuthService().isOwner)
                        SeccionFotosProgresoNube(
                            clienteId: widget.clienteId),
                      // 1.50 (B2a-13): la foto personal se
                      // mueve tras las Fotos de Progreso, en
                      // su misma pestaña: las fotos se
                      // ordenan por TAREA, no por origen.
                      // 1.25 T117 (F1-45): la foto personal del
                      // cliente también vive en la ficha principal
                      // (antes solo en la ficha de acceso, donde
                      // casi nadie la veía).
                      // Solo dueño, igual que allí: con otro rol el
                      // widget ni se construye ni se llama su RPC.
                      if (AuthService().isOwner)
                        SeccionFotoPersonal(
                          clienteId: widget.clienteId,
                          // 1.25 T58: el par de fotos con la
                          // de gestión y su visor.
                          fotoGestion: _foto,
                          onVerFotoGestion:
                              _foto != null ? _verFotoGrande : null,
                        ),
                      // v1.2.5 (#10): incidencias relacionadas con el cliente.
                      // 1.39 (Argón M2-07): tarjeta con estado
                      // PROPIO — la expansión vivía en el State
                      // de la ficha pero NO en la versión de
                      // CacheSeccionesFicha: la caché servía
                      // siempre la instancia colapsada y tocar
                      // una fila no expandía nada (puerta
                      // muerta). Con estado propio, su setState
                      // reconstruye la tarjeta sin pasar por la
                      // caché de secciones.
                      if (_incidencias.isNotEmpty) ...[
                        TarjetaIncidenciasFicha(
                            key: _claveSeccionIncidencias,
                            incidencias: _incidencias),
                        const SizedBox(
                            height: AppEspacio.md),
                      ],
                      // v1.3.9 (F1): acceso a la App de Clientes.
                      // v1.3.9 Sprint 1 (#14): también si tiene permiso can_generate_pin.
                      if (AuthService().isOwner ||
                          PermisosEntrenador().canGeneratePin)
                        SeccionAccesoAppFicha(
                          // 1.28 (M4-B1): llave estable para
                          // poder desplazar la lista hasta
                          // esta sección (ensureVisible).
                          key: _claveSeccionAcceso,
                          clienteId: widget.clienteId,
                          nombreCliente: nombre,
                          telefonoEfectivoWa:
                              _telefonoEfectivoWa(c),
                        ),
                      const SizedBox(height: AppEspacio.md),
                      // Congelación 0.5: sello y acciones de la
                      // pausa aprobada / solicitud pendiente
                      // (widget con estado propio; sin nada
                      // vigente no ocupa espacio; el entrenador
                      // solo ve la ventana, nunca el motivo).
                      SeccionCongelacionFicha(
                        clienteId: widget.clienteId,
                        // 1.39 (Argón M2-05): al cerrar una
                        // pausa, la ficha recarga (la
                        // insignia y el badge dependen del
                        // pagado_hasta que el cierre mueve).
                        alCambiar: () {
                          if (mounted) _cargar();
                        },
                      ),
                      const SizedBox(height: AppEspacio.md),
                      // 1.30 (§14): las marcas que el
                      // cliente registra en su app y su
                      // verificación por el personal
                      // (entrenadores y dueño: la guarda
                      // vive en el servidor).
                      SeccionMarcasAppFicha(
                        hijo: Tarjeta(
                        // Material propio transparente: un
                        // ListTile desnudo dentro de la caja
                        // tintada de Tarjeta dispara la
                        // aserción de fondo y tinta en debug
                        // (la familia cazada en D5).
                        child: Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                              Icons.emoji_events_rounded,
                              color: AppColores.naranja),
                          title: const Text('Marcas en la app',
                              style: AppTexto.subtitulo),
                          subtitle: const Text(
                              'Marcas personales del cliente y '
                              'su verificación por el personal',
                              style: AppTexto.secundario),
                          trailing: const Icon(
                              Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(context).push(
                            RutaIron(
                              builder: (_) => MarcasClienteScreen(
                                clienteId: widget.clienteId,
                                nombreCliente: nombre,
                              ),
                            ),
                          ),
                          ),
                        ),
                        ),
                      ),
                      // Etapa 4 · F3: tarjeta «Acciones» (antes
                      // botones sueltos): mismas acciones, mismas
                      // condiciones y mismos callbacks.
                      // (Progreso: Argón, archivo separado para no
                      // saturar ficha.dart.)
                      // E3-F (F-A §1.4): la tarjeta «Última
                      // medida: …» MUERE — repetía el último
                      // dato de la tarjeta de Medidas de la
                      // misma pestaña disfrazada de puerta.
                      // La puerta a Progreso es ahora el pie
                      // de la propia tarjeta de Medidas
                      // («Ver progreso completo ›»).
                      // 1.30 (Oleada 10, FICHA-12): la
                      // tarjeta ya no trae Progreso (su
                      // única puerta es la última medida)
                      // ni Renovar (junto a Membresía).
                      TarjetaAccionesCliente(
                        congelado: (_c?['estado'] as String?) ==
                            'congelado',
                        // Yunque 1.34 (C5-4): la congelación
                        // legada (sin aprobación ni devolución
                        // de días) es SOLO del dueño; el
                        // entrenador usa el sistema nuevo de
                        // solicitud/aprobación de pausas.
                        onCongelar: AuthService().isOwner
                            ? _congelar
                            : null,
                        // Yunque 2.34 (D-1): «A papelera»
                        // (cambiar_estado) es solo del
                        // dueño, como la congelación legada.
                        onPapelera: AuthService().isOwner
                            ? _aPapelera
                            : null,
                      ),
                      // Bloque 1: panel del dueño (antes disperso
                      // en el menú ⋮): regalo, Cuenta a la Casa,
                      // protegido, tarifa especial, datos
                      // sensibles y permisos, agrupados y solo
                      // dueño. 1.38 (G13): tarjeta PLEGADA —
                      // es administración ocasional y ocupaba
                      // ~390 dp permanentes en «App Clientes»;
                      // cerrada enseña su puerta y abierta, las
                      // filas de siempre, intactas.
                      if (AuthService().isOwner)
                        _TarjetaPlegableFicha(
                          key: const PageStorageKey<String>(
                              'ficha-plegable-dueno'),
                          icono: Icons.admin_panel_settings_rounded,
                          titulo: 'Panel del dueño',
                          // 1.50 (B2a-11): resumen DINÁMICO
                          // (ver resumenPanelDueno arriba).
                          resumen: resumenPanelDueno,
                          pestana: 2,
                          hijo: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // 1.50 (B2a-11): lo sensible va
                              // SEPARADO visualmente y el estado
                              // de protección se lee como fila
                              // propia al abrir el panel.
                              const Divider(height: 1),
                              const SizedBox(
                                  height: AppEspacio.sm),
                              Row(
                                children: [
                                  Icon(
                                      protegido
                                          ? Icons.shield_rounded
                                          : Icons
                                              .shield_outlined,
                                      size: 20,
                                      color: AppColores
                                          .textoSecundario(
                                              context)),
                                  const SizedBox(
                                      width: AppEspacio.md),
                                  Expanded(
                                    child: Text(
                                        protegido
                                            ? 'Cliente protegido'
                                            : 'Sin protección especial',
                                        style:
                                            AppTexto.cuerpo),
                                  ),
                                ],
                              ),
                              const SizedBox(
                                  height: AppEspacio.sm),
                              // 1.51 (Pieza A de campo, orden
                              // expresa de Jc 2026-12-15): el
                              // borrado físico VUELVE a la ficha
                              // como entrada del Panel del dueño
                              // — revierte a sabiendas el diseño
                              // de la v1.10 («solo en la
                              // Papelera»). Va PRIMERA del panel:
                              // es la acción de mayor peso del
                              // dueño y abrirla aquí no desplaza
                              // la geometría de reposo de las
                              // filas hermanas (todas quedan
                              // bajo ella). El flujo es EL de la
                              // Papelera, sin caminos nuevos:
                              // doble confirmación, selector de
                              // modo compartido y la misma op
                              // eliminar_cliente (ver
                              // _eliminarDefinitivoFlujo).
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                    Icons.delete_forever_rounded,
                                    color: AppColores.error,
                                    size: 20),
                                title: const Text(
                                    'Eliminar definitivamente',
                                    style: AppTexto.cuerpo),
                                subtitle: const Text(
                                    'Borra al cliente para siempre (con o sin estadísticas)',
                                    style: AppTexto.secundario),
                                onTap: _eliminarDefinitivo,
                              ),
                              if (!esCasa)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                      _regaloAnio != null
                                          ? Icons.send_rounded
                                          : Icons.card_giftcard_rounded,
                                      color: AppColores.textoSecundario(context),
                                      size: 20),
                                  title: Text(
                                      _regaloAnio != null
                                          ? 'Reenviar WhatsApp de regalo'
                                          : 'Regalar mensualidad',
                                      style: AppTexto.cuerpo),
                                  // 1.25 T117 (F1-39): el
                                  // rótulo dice la regla
                                  // REAL — el regalo no
                                  // exige que hoy sea el
                                  // cumpleaños; el candado
                                  // es anual.
                                  subtitle: const Text(
                                      '1 mes gratis · 1 vez al año',
                                      style: AppTexto.secundario),
                                  onTap: _regalarMes,
                                ),
                              // 1.36: Mes de cortesía — el
                              // regalo discrecional del dueño
                              // (op regalar_mes, sin candado
                              // anual). La Casa no recibe
                              // regalos (el servidor también
                              // lo rechaza) y un eliminado no
                              // es destino de cortesía.
                              if (!esCasa &&
                                  !LocalDb.esEliminadoDe(c))
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                      Icons.card_giftcard_rounded,
                                      color: AppColores.textoSecundario(context),
                                      size: 20),
                                  title: const Text(
                                      'Mes de cortesía',
                                      style: AppTexto.cuerpo),
                                  subtitle: const Text(
                                      '1 mes gratis · sin límite anual',
                                      style: AppTexto.secundario),
                                  onTap: _regalarMesCortesia,
                                ),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                    Icons.home_rounded,
                                    color: AppColores.alerta,
                                    size: 20),
                                title: Text(
                                    esCasa
                                        ? 'Quitar Cuenta a la Casa'
                                        : 'Pasar a Cuenta a la Casa',
                                    style: AppTexto.cuerpo),
                                onTap: () =>
                                    _cambiarCuentaCasa(!esCasa),
                              ),
                              // Cliente protegido (2026-10-26): solo
                              // el dueño ve este panel; el handler
                              // revalida y el servidor solo acepta
                              // la op del dueño.
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                    Icons.lock_rounded,
                                    color: AppColores.textoSecundario(context),
                                    size: 20),
                                title: Text(
                                    protegido
                                        ? 'Quitar Cliente protegido'
                                        : 'Marcar Cliente protegido',
                                    style: AppTexto.cuerpo),
                                subtitle: const Text(
                                    'Solo foto y nombre para entrenadores',
                                    style: AppTexto.secundario),
                                onTap: () =>
                                    _cambiarProtegido(!protegido),
                              ),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                    Icons.local_offer_rounded,
                                    color: AppColores.textoSecundario(context),
                                    size: 20),
                                title: const Text(
                                    'Tarifa especial',
                                    style: AppTexto.cuerpo),
                                subtitle: const Text(
                                    'Otorgar, editar o revocar (con motivo e historial)',
                                    style: AppTexto.secundario),
                                onTap: () async {
                                  // 1.36 H-B1 (136-479): la
                                  // ficha solo recarga si el
                                  // modal devolvió cambio.
                                  final cambio =
                                      await mostrarModalTarifaEspecial(
                                    context,
                                    clienteId: widget.clienteId,
                                    clienteNombre:
                                        '${_c?['nombre'] ?? ''}',
                                  );
                                  if (cambio) _cargar();
                                },
                              ),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                    Icons.security_rounded,
                                    color: AppColores.textoSecundario(context),
                                    size: 20),
                                title: const Text(
                                    'Datos sensibles',
                                    style: AppTexto.cuerpo),
                                subtitle: const Text(
                                    'Pagado hasta (solo el dueño)',
                                    style: AppTexto.secundario),
                                onTap: _editarSensible,
                              ),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                    Icons.help_outline_rounded,
                                    color: AppColores.textoSecundario(context),
                                    size: 20),
                                title: const Text(
                                    'Permisos explicados',
                                    style: AppTexto.cuerpo),
                                subtitle: const Text(
                                    'Qué permite cada permiso, en sencillo',
                                    style: AppTexto.secundario),
                                onTap: () =>
                                    mostrarPermisosExplicados(context),
                              ),
                            ],
                          ),
                        ),
                      // 1.36 H-B1 (136-478): UN solo
                      // espaciado final, igual para todos
                      // los roles (antes el dueño sumaba un
                      // md extra sobre el lg común).
                      const SizedBox(
                          height: AppEspacio.lg),
    ];
  }

  /// 1.28 (ítem fijo): empareja cada sección con su clave
  /// estable y su versión. La clave es el tipo del widget +
  /// su ordinal entre los de su tipo (estable mientras la
  /// composición no cambie; y si la composición cambia es
  /// porque _cargar subió _datosVersion y TODAS las versiones
  /// cambian a la vez). La versión base lleva la foto de
  /// datos y el brillo del tema (Gestión puede cambiar de
  /// tema en caliente y las secciones hornean colores al
  /// construirse); la cabecera y la foto personal suman la
  /// identidad de _foto, y el historial el filtro vigente.
  List<({String clave, Object version, Widget widget})> _itemsFicha(
    BuildContext context, {
    required Map<String, dynamic> c,
    required bool esCasa,
    required bool pausado,
    required bool vencido,
    required int? dias,
    required Color colorMarco,
    required String nombre,
    required bool protegido,
  }) {
    final crudos = _seccionesCrudas(
      context,
      c: c,
      esCasa: esCasa,
      pausado: pausado,
      vencido: vencido,
      dias: dias,
      colorMarco: colorMarco,
      nombre: nombre,
      protegido: protegido,
    );
    final versionBase =
        Object.hash(_datosVersion, Theme.of(context).brightness);
    final versionFoto =
        Object.hash(versionBase, identityHashCode(_foto));
    final conteo = <String, int>{};
    return [
      for (final w in crudos)
        (
          clave: _claveSeccion(w, conteo),
          version: _versionSeccion(w, versionBase, versionFoto),
          widget: w,
        ),
    ];
  }

  String _claveSeccion(Widget w, Map<String, int> conteo) {
    final tipo = w.runtimeType.toString();
    final n = (conteo[tipo] ?? 0) + 1;
    conteo[tipo] = n;
    return '${tipo}_$n';
  }

  Object _versionSeccion(Widget w, Object versionBase, Object versionFoto) {
    // 1.34 (G-1): la cabecera lleva ADEMÁS la señal del
    // flujo de foto en curso (fotoOcupada) sumada a su
    // versión: la caché sirve la instancia construida si
    // la versión no cambia, y sin este sumando seguiría
    // sirviendo la cabecera con el botón habilitado — la
    // guarda de reentrada (campo del State) funcionaría
    // igual, pero la señal visual nunca se pintaría.
    // 1.36 H-C1 (136-467): la cabecera ya no va envuelta
    // en FadeEntrada; su versión se casa directa.
    if (w is CabeceraFicha) {
      return Object.hash(versionFoto, _fotoDialogoEnCurso);
    }
    if (w is FadeEntrada || w is SeccionFotoPersonal) return versionFoto;
    // 1.28 (M4-B4): «qué le falta» depende también de la
    // foto (su pendiente «sin foto» llega en segundo plano
    // sin subir _datosVersion): suma la versión de foto.
    // Su pendiente de acceso lo resuelve el propio widget
    // con estado local, como la sección «Acceso App».
    if (w is SeccionQueFaltaFicha) {
      return Object.hash(versionBase, versionFoto);
    }
    if (w is TarjetaHistorialFicha) {
      // 1.29 (FB-03): la ampliación del historial también
      // invalida la tarjeta memoizada.
      return Object.hash(
          versionBase, _filtroHistorial, _historialCompleto);
    }
    return versionBase;
  }

  /// 1.25 T117 (F1-44): «5 de diciembre» desde el carnet,
  /// o null si el carnet no trae una fecha válida.
  String? _textoCumple(Map<String, dynamic> c) {
    final nac = fechaNacDeCarnet('${c['carnet'] ?? ''}');
    if (nac == null) return null;
    final iso = '${nac.year.toString().padLeft(4, '0')}-'
        '${nac.month.toString().padLeft(2, '0')}-'
        '${nac.day.toString().padLeft(2, '0')}';
    return fechaLargaCorta(iso);
  }

  /// 1.25 T117 (F1-44): detalle de la Cuenta a la Casa —
  /// «desde el 03/10/2026 · por Jc · hermana» con las
  /// partes que el espejo traiga; null si no trae ninguna.
  String? _textoDetalleCasa(Map<String, dynamic> c) {
    final partes = <String>[
      if ('${c['cuenta_casa_en'] ?? ''}'.trim().isNotEmpty)
        'desde el ${fmtFecha(c['cuenta_casa_en'] as String?)}',
      if ('${c['cuenta_casa_por'] ?? ''}'.trim().isNotEmpty)
        'por ${c['cuenta_casa_por']}',
      if ('${c['cuenta_casa_motivo'] ?? ''}'.trim().isNotEmpty)
        '${c['cuenta_casa_motivo']}',
    ];
    return partes.isEmpty ? null : partes.join(' · ');
  }

  /// Bloque 1: ¿el cliente cumple años hoy? Usa fechaNacDeCarnet,
  /// la misma fuente única que la edad (el carnet de 6 dígitos es
  /// la fecha de nacimiento; no hay otro campo que mande).
  bool _esCumpleHoy(Map<String, dynamic>? c) {
    final nac = fechaNacDeCarnet('${c?['carnet'] ?? ''}');
    if (nac == null) return false;
    final hoy = ahoraHabana();
    // Argón Clientes #4: con la regla ÚNICA 29-feb → 1-mar
    // (mesDiaCumple): sin ella, la ficha no mostraba el banner
    // el 1 de marzo en años no bisiestos mientras la pantalla
    // de Cumpleaños y la bandeja sí felicitaban.
    final celeb = mesDiaCumple(nac.month, nac.day, hoy.year);
    return celeb.mes == hoy.month && celeb.dia == hoy.day;
  }

  /// Bloque 1: teléfono tocable para WhatsApp. Solo abre wa.me: NO
  /// guarda nada en el historial (regla «compartir nunca registra»).
  Future<void> _abrirWhatsAppTelefono() async {
    // Argón Clientes #5: mismo orden que _mostrarDialogoWhatsApp
    // (movil primero): en clientes migrados el celular vive en
    // movil y telefono puede traer el carnet u otro dato, y el
    // toque directo fallaba aunque el regalo sí abría WhatsApp.
    // 1.25 T17: el teléfono efectivo único.
    final tel = _telefonoEfectivoWa(_c);
    if (tel.length < 8) {
      if (!mounted) return;
      mostrarSnack(context, 'Este cliente no tiene un teléfono válido registrado.', significado: SignificadoChip.alerta);
      return;
    }
    final url = Uri.parse('https://wa.me/$tel');
    // 136-320: bool comprobado.
    // 1.50 (A6a-25): launchUrl también puede LANZAR (sin app
    // que responda, canal caído): se captura igual que el false.
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      AppLog.error('ficha abrir WhatsApp teléfono', '$e');
      ok = false;
    }
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp.',
          significado: SignificadoChip.alerta);
    }
  }

  /// 1.41 (G41-FICHA, matiz M2): el toque del ancla del
  /// teléfono de la cabecera cuando el número NO vale
  /// para wa.me — la etiqueta dice «Teléfono» y el toque
  /// LLAMA (el mismo tel:+53 de Buscar). Como el toque
  /// de WhatsApp: solo abre el marcador, no registra
  /// nada.
  Future<void> _llamarTelefonoFicha() async {
    final c = _c;
    if (c == null) return;
    final visible = _telefonoEfectivoVisible(c);
    final local = visible != '—' ? visible : _telefonoEfectivoWa(c);
    if (local.isEmpty) return;
    // 1.50 (A6a-25): la excepción de launchUrl se captura
    // igual que el false.
    bool ok;
    try {
      ok = await launchUrl(Uri.parse('tel:+53$local'),
          mode: LaunchMode.externalApplication);
    } catch (e) {
      AppLog.error('ficha llamar teléfono', '$e');
      ok = false;
    }
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir el marcador.',
          significado: SignificadoChip.alerta);
    }
  }

  /// 1.30 FICHA-02 (FIJO): avisar el vencimiento desde la
  /// tarjeta de Membresía. Abre wa.me con EL mensaje de la
  /// bandeja según el estado (mensajeWaSegunEstado: la
  /// fuente única que comparten la bandeja y Buscar, con
  /// su línea de mensaje automático) al teléfono efectivo
  /// de siempre. Como el toque del teléfono: solo abre
  /// WhatsApp, no registra nada.
  Future<void> _avisarVencimientoWhatsApp() async {
    final tel = _telefonoEfectivoWa(_c);
    if (tel.length < 8) {
      if (!mounted) return;
      mostrarSnack(context, 'Este cliente no tiene un teléfono válido registrado.', significado: SignificadoChip.alerta);
      return;
    }
    final mensaje = mensajeWaSegunEstado(_c ?? const {});
    final url = Uri.parse(
        'https://wa.me/$tel?text=${Uri.encodeComponent(mensaje)}');
    // 136-320: bool comprobado.
    final ok =
        await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp.',
          significado: SignificadoChip.alerta);
    }
  }

  /// Iniciales para el placeholder de foto.

  /// Bloque 1: barra del mes pagado (del último pago al
  /// vencimiento). Si no hay fechas válidas, no ocupa espacio.


  /// Fila de información con icono.


  // ============================================================
  // v1.3.9 (F1): Acceso a la App de Clientes
  // ============================================================
  // 1.28 (ítem fijo + A8): la sección vive ahora en
  // ficha_acceso_app.dart como SeccionAccesoAppFicha, con su
  // carga y sus acciones locales. Aquí ya no queda nada de
  // ella: ni su setState global ni sus ramas que mentían
  // («sin acceso» mientras el caché aún cargaba).

  /// Resumen 360: totales del cliente.
  /// Bloque 1: línea de tiempo única de la ficha (pagos + ventas de
  /// suplementos y servicios), con filtros Todo / Pagos / Ventas.
  /// Los pagos conservan su color por método (efectivo verde,
  /// transferencia azul, como en Pagos del día) y el botón de
  /// corregir del dueño. El acumulado de servicios (idea de Jc
  /// v1.8.1) se conserva arriba cuando se ven ventas.
  /// D-13 (1.21): construcción de las entradas de la línea de
  /// tiempo, separada del build: se calcula UNA vez por carga
  /// (en _cargar) y se cachea; el build solo aplica el filtro
  /// vigente sobre la lista ya ordenada.
  List<Map<String, dynamic>> _construirEntradas() {
    final entradas = <Map<String, dynamic>>[];
    // Argón Clientes #6: la deuda de fiado se anuncia en la
    // propia ficha (antes solo salía en el Estado de cuenta).
    final deudaCup = _fiadoPendiente['CUP'] ?? 0;
    final deudaUsd = _fiadoPendiente['USD'] ?? 0;
    if (deudaCup > 0 || deudaUsd > 0) {
      final partes = [
        if (deudaCup > 0) '${fmtMonto(deudaCup)} CUP',
        if (deudaUsd > 0) '${fmtMonto(deudaUsd)} USD',
      ];
      entradas.add({
        'tipo': 'fiado',
        'fecha': '',
        'titulo': 'Suplemento fiado por pagar',
        'subtitulo': 'Deuda pendiente · se salda en el Estado '
            'de cuenta',
        'trailing': partes.join(' + '),
        'icono': Icons.receipt_long_rounded,
        'color': AppColores.error,
      });
    }
    for (final p in _pagos) {
      final metodo = '${p['metodo'] ?? ''}';
      // 1.23 (backlog de campo): quién cobró, como segunda
      // línea del subtítulo — solo si el espejo trae el dato
      // (las filas viejas sin registrado_por quedan de una
      // sola línea, sin «No registrado»).
      final cobradoPor = textoCobradoPor(p['registrado_por']);
      entradas.add({
        'tipo': 'pago',
        'fecha': '${p['fecha'] ?? ''}',
        'titulo': metodo == 'cortesia'
            ? '${etiquetaMetodoPagoFicha(metodo)} (regalo)'
            : etiquetaMetodoPagoFicha(metodo),
        'trailing': '${fmtMonto(p['monto'])} CUP',
        'subtitulo':
            '${fmtFecha(p['fecha'] as String?)} · ${etiquetaPeriodo(p)}'
            '${cobradoPor.isEmpty ? '' : '\n$cobradoPor'}',
        'icono': metodo == 'cortesia'
            ? Icons.card_giftcard_rounded
            : metodo == 'transferencia'
                ? Icons.smartphone_rounded
                : Icons.payments_rounded,
        // F2 (estéticas 1.19): el color distingue el tipo de un
        // vistazo — cobro en verde, transferencia en azul, regalo
        // en ámbar (antes el regalo iba también en verde).
        'color': metodo == 'cortesia'
            ? AppColores.alerta
            : metodo == 'transferencia'
                ? AppColores.info
                : AppColores.exito,
        'pago': p,
      });
    }
    for (final s in _suplementos) {
      // 1.25 T117 (F1-44): la venta FIADA se marca — antes
      // se pintaba igual que una pagada y la deuda solo se
      // descubría en el Estado de cuenta. Saldada, la marca
      // desaparece (la deuda ya no existe).
      // Yunque 3 (K2-1): predicado tolerante de la casa —
      // el cast estricto explotaba con la fila en bool que
      // E-1 legitimó (es_fiado: true) y tumbaba la carga del
      // historial de esta misma ficha.
      final esFiado = esFiadoPendienteVenta(s);
      // 1.49 (A6a-05): total y moneda UNA vez por venta
      // (antes totalVentaRegistrado y monedaDe se llamaban
      // dos veces para la misma fila: trailing y monto).
      final totalVenta = totalVentaRegistrado(s);
      final monedaVenta = LocalDb.monedaDe(s);
      entradas.add({
        'tipo': 'venta',
        'fecha': '${s['fecha'] ?? ''}',
        'titulo':
            '${s['suplemento_nombre'] ?? s['nombre'] ?? 'Suplemento'} x${s['cantidad'] ?? 1}',
        'subtitulo':
            '${fmtFecha(s['fecha'] as String?)} · $monedaVenta${esFiado ? ' · FIADO' : ''}',
        // Yunque 2.34 (C-2/E-3): el total REGISTRADO manda
        // (totalVentaRegistrado, la regla de C4-3): con el
        // precio unitario solo, una venta de cantidad 2 se
        // veía y sumaba a la mitad en la fila, en los
        // subtotales por mes y en «Comprado en total».
        'trailing': '${fmtMonto(totalVenta)} $monedaVenta',
        'icono': Icons.shopping_bag_rounded,
        'color': AppColores.naranja,
        // 1.30 FICHA-05: monto estructurado para las
        // sumas de la cabecera de mes (antes solo vivía
        // como texto en 'trailing').
        'montoVenta': totalVenta,
        'monedaVenta': monedaVenta,
      });
    }
    for (final s in _serviciosHist) {
      final casa = (s['casa'] as num?)?.toInt() == 1;
      entradas.add({
        'tipo': 'venta',
        'fecha': '${s['fecha'] ?? ''}',
        'titulo': switch ('${s['tipo']}') {
          'dosis_sin_agua' => 'Dosis',
          'dosis_con_agua' => 'Dosis con agua',
          'agua_suelta' => 'Agua',
          _ => 'Servicio',
        },
        // 1.25 T117 (F1-44): sin separadores colgando —
        // solo entran las partes que traen dato.
        'subtitulo': [
          fmtFecha(s['fecha'] as String?),
          if (casa)
            'Cuenta a la Casa'
          else if ('${s['metodo'] ?? ''}'.isNotEmpty)
            etiquetaMetodoPagoFicha(s['metodo']),
          if ('${s['registrado_por_nombre'] ?? ''}'.isNotEmpty)
            '${s['registrado_por_nombre']}',
        ].join(' · '),
        'trailing': casa
            ? 'Casa'
            : '${fmtMonto(((s['precio_unitario'] as num?)?.toDouble() ?? 0) * ((s['cantidad'] as num?)?.toDouble() ?? 0))} CUP',
        // 1.30 FICHA-05: monto estructurado para las
        // sumas de la cabecera de mes. La Casa no es
        // venta (null: no cuenta ni suma); el reverso
        // netea por su signo, como en el agregado de
        // la casa (resumenServiciosDeCliente).
        'montoVenta': casa
            ? null
            : ((s['precio_unitario'] as num?)?.toDouble() ?? 0) *
                ((s['cantidad'] as num?)?.toDouble() ?? 0),
        'monedaVenta': 'CUP',
        'icono': (s['reverso_de'] as num?) != null
            ? Icons.undo_rounded
            : Icons.bolt_rounded,
        // F2: la anulación (reverso) va en rojo, no en naranja.
        'color': (s['reverso_de'] as num?) != null
            ? AppColores.error
            : AppColores.naranja,
      });
    }
    DateTime? fechaDe(Map<String, dynamic> e) {
      final f = '${e['fecha'] ?? ''}';
      if (f.length < 10) return null;
      // Argón #7B-7: no truncar la hora o los movimientos del mismo
      // día pierden su orden intradía.
      return DateTime.tryParse(f) ?? DateTime.tryParse(f.substring(0, 10));
    }

    // 1.49 (A6a-05): cada fecha se parsea UNA vez y el
    // comparador solo compara DateTime ya resueltos (antes
    // re-parseaba por cada comparación del sort: O(n log n)
    // parseos del mismo texto). Mismo criterio de orden:
    // descendente, sin fecha al final, empates en 0.
    final fechasEntradas = <Map<String, dynamic>, DateTime?>{
      for (final e in entradas) e: fechaDe(e),
    };
    entradas.sort((a, b) {
      final fa = fechasEntradas[a];
      final fb = fechasEntradas[b];
      if (fa == null && fb == null) return 0;
      if (fa == null) return 1;
      if (fb == null) return -1;
      return fb.compareTo(fa);
    });
    return entradas;
  }



  /// Fila de la línea de tiempo del historial (V18): riel vertical
  /// que une los eventos, icono semántico en círculo tintado según
  /// el tipo (F2 de la 1.19), título, detalle con fecha y monto
  /// alineado a la derecha en todos los tipos; en pagos con permiso
  /// de administrador, el botón de corregir va junto al monto.


  /// T4 (1.20) vía Bloque 2 Paso 1: conciliar una
  /// transferencia desde el historial (el diálogo y la
  /// recarga viven en la ficha; la fila del historial es
  /// una vista tonta que solo invoca el callback).
  // 1.50 (A6a-18): también bajo la guardia única — el doble
  // toque ya no abre dos diálogos de conciliación.
  Future<void> _conciliarDesdeHistorial(Map<String, dynamic> pago) =>
      _conGuardaFicha(() => _conciliarDesdeHistorialFlujo(pago));

  Future<void> _conciliarDesdeHistorialFlujo(
      Map<String, dynamic> pago) async {
    final okConc = await mostrarDialogoConciliar(
      context,
      pago: pago,
      nombreCliente: '${_c?['nombre'] ?? ''}',
    );
    if (okConc && mounted) _cargar();
  }

  /// W8 (1.20): reenviar el recibo de un pago del
  /// historial por WhatsApp al teléfono del cliente (el
  /// mismo texto que el recibo de la bandeja, con su línea
  /// automática).
  Future<void> _reenviarRecibo(Map<String, dynamic> p) async {
    final c = _c;
    if (c == null) return;
    final texto = textoReciboPago(
      nombre: '${c['nombre'] ?? ''}',
      monto: (p['monto'] as num?) ?? 0,
      metodo: '${p['metodo'] ?? ''}',
      fechaIso: '${p['fecha'] ?? ''}',
      cobradoPor: '${p['registrado_por'] ?? ''}',
      // 1.31 (Yunque A): la línea «✅ Vigente hasta» del recibo
      // lleva el pagado_hasta vigente del cliente.
      vigenteHastaIso: '${c['pagado_hasta'] ?? ''}',
    );
    // 1.25 T17: el recibo va al teléfono EFECTIVO (movil
    // primero), el mismo que la ficha enseña.
    final wa = _telefonoEfectivoWa(c);
    if (wa.isEmpty) {
      if (mounted) {
        mostrarSnack(
            context, 'Este cliente no tiene teléfono registrado.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    final ok = await launchUrl(
      Uri.parse(
          'https://wa.me/$wa?text=${Uri.encodeComponent(texto)}'),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp',
          significado: SignificadoChip.error);
    }
  }

  /// F1 (1.20): ver la foto del comprobante de un pago por
  /// transferencia. Orden: archivo local de este teléfono →
  /// ruta exacta guardada → ruta determinista (.webp y luego
  /// .jpg) vía FotoCache (bucket de fotos, con la sesión).
  // 1.50 (A6a-24): guarda de reentrada del comprobante (el
  // doble toque apilaba descargas y diálogos).
  bool _verComprobanteEnCurso = false;

  Future<void> _verComprobante(String uuid) async {
    if (_verComprobanteEnCurso) return;
    _verComprobanteEnCurso = true;
    try {
      await _verComprobanteFlujo(uuid);
    } finally {
      _verComprobanteEnCurso = false;
    }
  }

  Future<void> _verComprobanteFlujo(String uuid) async {
    File? local;
    Object? errorDescarga;
    try {
      final fila = await ComprobantesService.instance.filaDe(uuid);
      final ruta = fila?['ruta_local'] as String?;
      if (ruta != null) {
        final f = File(ruta);
        if (await f.exists() && await f.length() > 0) local = f;
      }
      if (local == null) {
        final exacta = fila?['storage_path'] as String?;
        if (exacta != null && exacta.isNotEmpty) {
          local = await FotoCache.instance.obtener(exacta);
        }
      }
      if (local == null) {
        for (final ext in ['webp', 'jpg']) {
          local = await FotoCache.instance
              .obtener(rutaStorageComprobante(uuid, ext));
          if (local != null) break;
        }
      }
    } catch (e) {
      // 1.50 (A6a-24): el fallo ya NO se disfraza de «aún no
      // está disponible»: se registra y se anuncia como fallo.
      errorDescarga = e;
      AppLog.error('ficha ver comprobante', '$e');
    }
    if (!mounted) return;
    if (errorDescarga != null) {
      mostrarSnack(context,
          'No se pudo descargar el comprobante. Revisa la conexión e inténtalo de nuevo.',
          significado: SignificadoChip.error);
      return;
    }
    if (local == null) {
      mostrarSnack(context,
          'El comprobante aún no está disponible en este teléfono',
          significado: SignificadoChip.alerta);
      return;
    }
    final archivo = local;
    await showDialog<void>(
      context: context,
      builder: (ctx) => DialogoApp(
        titulo: 'Comprobante de la transferencia',
        iconoTitulo: Icons.image_rounded,
        // 20×20 T2 · S03-85: el comprobante va ACOTADO
        // en alto y con zoom (InteractiveViewer): a pelo,
        // la letra de una transferencia quedaba ilegible
        // al alto natural del diálogo. Solo visualización:
        // el registro no se toca.
        contenido: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.6),
          child: InteractiveViewer(
            child: Image.file(archivo,
                // 1.49 (A6a-07): acotado al ancho físico de la
                // pantalla, que es lo máximo que el diálogo pinta.
                cacheWidth: (MediaQuery.sizeOf(context).width *
                        MediaQuery.devicePixelRatioOf(context))
                    .round(),
                errorBuilder: (context, error, stackTrace) =>
                    const Text(
                        'No se pudo mostrar la imagen del comprobante.')),
          ),
        ),
        acciones: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }



  /// Texto amigable para "Inscrito por" (v1.1).
  /// Los importados del Excel muestran "Migración del sistema anterior".
  String _textoInscritoPor(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    if (raw.startsWith('Excel')) {
      return 'Migración del sistema anterior';
    }
    return raw;
  }
}

/// Resultado del diálogo «Editar cliente» de la ficha.
typedef _DatosEditarCliente = ({
  String nombre,
  String telefono,
  String carnet,
  String sexo,
});

/// 1.30 (Oleada 7, clase B): diálogo «Editar cliente» con sus
/// controladores en el State (antes vivían en _editar() sin
/// dispose). v1.10.0 (Bloque 2, Argón ajuste 4): edita SOLO
/// datos BÁSICOS (nombre, teléfono, carnet, sexo). 1.30
/// FICHA-10: el campo de teléfono enseña el EFECTIVO.
/// 1.35 (CAMPO-2): la presentación se rehizo con los
/// campos de la casa (ver el build del State).
class _DialogoEditarCliente extends StatefulWidget {
  const _DialogoEditarCliente({
    required this.nombreInicial,
    required this.telefonoInicial,
    required this.carnetInicial,
    required this.sexoInicial,
    required this.alElegirDeContactos,
  });
  final String nombreInicial;
  final String telefonoInicial;
  final String carnetInicial;
  final String sexoInicial;
  final Future<String?> Function(BuildContext) alElegirDeContactos;

  @override
  State<_DialogoEditarCliente> createState() => _DialogoEditarClienteState();
}

class _DialogoEditarClienteState extends State<_DialogoEditarCliente> {
  late final TextEditingController _nombreCtrl;
  late final TextEditingController _telefonoCtrl;
  late final TextEditingController _carnetCtrl;
  late String _sexo;
  // v1.5.0 (Bloque G): aviso de fecha de carnet imposible (no bloquea).
  late bool _carnetInvalido;

  @override
  void initState() {
    super.initState();
    _nombreCtrl = TextEditingController(text: widget.nombreInicial);
    _telefonoCtrl = TextEditingController(text: widget.telefonoInicial);
    _carnetCtrl = TextEditingController(text: widget.carnetInicial);
    _sexo = widget.sexoInicial;
    _carnetInvalido = carnetFechaInvalida(_carnetCtrl.text);
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _telefonoCtrl.dispose();
    _carnetCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.35 (CAMPO-2, corrección de la reconciliación §3.2):
    // la presentación se rehace con el patrón de campos de
    // la casa — el mismo de Inscribir — corrigiendo los
    // cuatro defectos de campo de Jc sobre la 1.34:
    // etiquetas montadas sobre el borde y recortadas
    // (TextField crudo → CampoTexto/CampoTelefono de la
    // casa), el teléfono más estrecho que los demás con el
    // icono de contactos flotando fuera (la acción pasa a
    // sufijo DENTRO del campo, a ancho completo), el sexo
    // como dos pastillas sueltas (etiqueta encima y la
    // fila de chips con su icono, como en Inscribir) y el
    // ritmo de espacios roto (SizedBox de 8 sueltos → el
    // ritmo AppEspacio de los formularios). SOLO cambia la
    // presentación: mismos campos, mismas validaciones (el
    // aviso del carnet intacto; la validación de guardado
    // sigue en _editar) y el mismo resultado
    // (_DatosEditarCliente con los textos de siempre; el
    // teléfono vuelve en dígitos y quien llama lo
    // sanitiza, como hasta hoy).
    return DialogoApp(
      titulo: 'Editar cliente',
      iconoTitulo: Icons.edit_rounded,
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CampoTexto(
              controller: _nombreCtrl,
              etiqueta: 'Nombre',
            ),
            const SizedBox(height: AppEspacio.md),
            CampoTelefono(
              controller: _telefonoCtrl,
              etiqueta: 'Teléfono (8 dígitos)',
              sufijo: IconButton(
                tooltip: 'Elegir de contactos',
                icon: Icon(Icons.contacts_rounded,
                    color: AppColores.textoSecundario(context)),
                onPressed: () async {
                  final tel = await widget.alElegirDeContactos(context);
                  // 1.39 (Argón M2-15): sin la guarda de
                  // mounted, cerrar el diálogo con el
                  // selector de contactos abierto lanzaba
                  // setState() tras dispose al volver.
                  if (mounted && tel != null && tel.isNotEmpty) {
                    setState(() => _telefonoCtrl.text = tel);
                  }
                },
              ),
            ),
            const SizedBox(height: AppEspacio.md),
            CampoTexto(
              controller: _carnetCtrl,
              etiqueta: 'Carnet',
              icono: Icons.badge_rounded,
              teclado: TextInputType.number,
              formateadores: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (v) =>
                  setState(() => _carnetInvalido = carnetFechaInvalida(v)),
            ),
            // v1.5.0 (Bloque G): aviso sin bloquear el guardado.
            if (_carnetInvalido) const AvisoFechaCarnet(),
            const SizedBox(height: AppEspacio.md),
            const Text('Sexo:', style: AppTexto.cuerpo),
            const SizedBox(height: AppEspacio.sm),
            // 1.25 T117 (F1-48): la palabra entera — «M»/«F»
            // obligaban a saber el código. El valor
            // guardado no cambia ('M'/'F'). Wrap y no la
            // Row de Inscribir: el diálogo es más estrecho
            // que la pantalla de inscribir y la fila
            // desbordaba (Jornada 1 de la 1.34); con la
            // etiqueta encima y el mismo ritmo, los chips
            // fluyen sin recortarse cuando no caben.
            Wrap(
              spacing: AppEspacio.sm,
              runSpacing: AppEspacio.sm,
              children: [
                ChoiceChip(
                    label: const Text('Masculino'),
                    avatar: const Icon(Icons.male_rounded, size: 18),
                    selected: _sexo == 'M',
                    onSelected: (_) => setState(() => _sexo = 'M')),
                ChoiceChip(
                    label: const Text('Femenino'),
                    avatar: const Icon(Icons.female_rounded, size: 18),
                    selected: _sexo == 'F',
                    onSelected: (_) => setState(() => _sexo = 'F')),
              ],
            ),
          ],
        ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        ElevatedButton(
            onPressed: () => Navigator.pop(context, (
                  nombre: _nombreCtrl.text,
                  telefono: _telefonoCtrl.text,
                  carnet: _carnetCtrl.text,
                  sexo: _sexo,
                )),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColores.naranja,
            ),
            child: const Text('Guardar')),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo del motivo de Cuenta a
/// la Casa con su controlador en el State. Devuelve el
/// motivo (recortado) o null si se cancela.
class _DialogoMotivoCuentaCasa extends StatefulWidget {
  const _DialogoMotivoCuentaCasa(
      {required this.activar, required this.nombre});
  final bool activar;
  final String nombre;

  @override
  State<_DialogoMotivoCuentaCasa> createState() =>
      _DialogoMotivoCuentaCasaState();
}

class _DialogoMotivoCuentaCasaState extends State<_DialogoMotivoCuentaCasa> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: widget.activar
          ? 'Pasar a Cuenta a la Casa'
          : 'Quitar Cuenta a la Casa',
      iconoTitulo: Icons.home_rounded,
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.activar
              ? '${widget.nombre} tendrá acceso permanente sin pagar ni '
                  'vencer. No contará en nómina, vencimientos ni '
                  'ingresos.'
              : '${widget.nombre} volverá a ser un cliente normal: regirá '
                  'su «pagado hasta» actual.'),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            decoration: const InputDecoration(
              labelText: 'Motivo (opcional)',
              hintText: 'Ej.: hermana del dueño, cortesía…',
              border: OutlineInputBorder(),
            ),
            maxLength: 120,
          ),
        ],
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: Text(widget.activar ? 'Pasar a la Casa' : 'Quitar'),
        ),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Anular pago» de la
/// ficha con su controlador en el State. Devuelve el
/// motivo tecleado o null si se cancela.
/// 1.32 (O2F2, Pieza 4): la anulación de un pago deja de
/// confirmarse con un botón y pasa a una HOJA con el
/// carril de deslizar (la primitiva no puede vivir dentro
/// de un AlertDialog: su LayoutBuilder no responde las
/// dimensiones intrínsecas que el diálogo pide). El
/// deslizador solo se habilita con el motivo escrito; el
/// llamador conserva su guarda de motivo vacío.
class _DialogoAnularPagoFicha extends StatefulWidget {
  // 1.50 (B2b-02, la CRÍTICA del bloque): la hoja de anular
  // IDENTIFICA el pago — resumen inmutable (importe, fecha
  // y método) que el llamador compone desde el pago real.
  const _DialogoAnularPagoFicha({required this.resumenPago});

  final String resumenPago;

  static Future<String?> mostrar(BuildContext context,
      {required String resumenPago}) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) =>
          _DialogoAnularPagoFicha(resumenPago: resumenPago),
    );
  }

  @override
  State<_DialogoAnularPagoFicha> createState() =>
      _DialogoAnularPagoFichaState();
}

class _DialogoAnularPagoFichaState extends State<_DialogoAnularPagoFicha> {
  late final TextEditingController _motivoCtrl;

  @override
  void initState() {
    super.initState();
    _motivoCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _motivoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: AppEspacio.lg,
        right: AppEspacio.lg,
        top: AppEspacio.sm,
        bottom: MediaQuery.of(context).viewInsets.bottom +
            AppEspacio.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.cancel_rounded, color: AppColores.error),
              SizedBox(width: AppEspacio.sm),
              Text('Anular pago', style: AppTexto.titulo),
            ],
          ),
          const SizedBox(height: AppEspacio.md),
          const Text('¿Seguro? El pago quedará anulado en el sistema. '
              'Esta acción se sincronizará.'),
          const SizedBox(height: 12),
          // 1.50 (B2b-02): el resumen INMUTABLE del pago,
          // sobre el campo del motivo: qué se anula se lee
          // antes de escribir por qué.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppEspacio.md),
            decoration: BoxDecoration(
              color: AppColores.superficie(context),
              borderRadius: BorderRadius.circular(AppRadio.md),
              border: Border.all(color: AppColores.borde(context)),
            ),
            child: Text(widget.resumenPago,
                style: AppTexto.cuerpo
                    .copyWith(fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _motivoCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Motivo (obligatorio)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: AppEspacio.lg),
          DeslizarConfirmar(
            texto: 'Desliza para anular',
            textoConfirmando: 'Anulando…',
            habilitado: _motivoCtrl.text.trim().isNotEmpty,
            soloConsentimiento: true,
            onConfirmar: () =>
                Navigator.pop(context, _motivoCtrl.text),
          ),
          const SizedBox(height: AppEspacio.sm),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
                onPressed: () => Navigator.pop(context),
                // 1.50 (B2b-02): «Cancelar», como en el resto
                // de diálogos de la casa (fuera el «No»).
                child: const Text('Cancelar')),
          ),
        ],
      ),
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Editar pago» de la
/// ficha con sus controladores y el método en el State.
/// Devuelve el mismo mapa que devolvía el StatefulBuilder.
class _DialogoEditarPagoFicha extends StatefulWidget {
  const _DialogoEditarPagoFicha({
    required this.montoInicial,
    required this.fechaInicial,
    required this.metodoInicial,
  });
  final String montoInicial;
  final String fechaInicial;
  final String metodoInicial;

  @override
  State<_DialogoEditarPagoFicha> createState() =>
      _DialogoEditarPagoFichaState();
}

class _DialogoEditarPagoFichaState extends State<_DialogoEditarPagoFicha> {
  late final TextEditingController _montoCtrl;
  // SL-2 G03-9: la fecha ya NO se teclea en ISO: vive como
  // DateTime y la elige el CampoFecha de la casa (su
  // validación es la del selector, no un RegExp).
  late DateTime? _fecha;
  late final TextEditingController _motivoCtrl;
  late String _metodo;

  @override
  void initState() {
    super.initState();
    _montoCtrl = TextEditingController(text: widget.montoInicial);
    _fecha = DateTime.tryParse(widget.fechaInicial);
    _motivoCtrl = TextEditingController();
    _metodo = widget.metodoInicial;
  }

  @override
  void dispose() {
    _montoCtrl.dispose();
    _motivoCtrl.dispose();
    super.dispose();
  }

  /// La fecha elegida en ISO (AAAA-MM-DD), el formato que
  /// viaja en la op; '' si el selector quedó sin fecha.
  String get _fechaIso {
    final f = _fecha;
    if (f == null) return '';
    String dos(int n) => n.toString().padLeft(2, '0');
    return '${f.year.toString().padLeft(4, '0')}-${dos(f.month)}-${dos(f.day)}';
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Editar pago',
      iconoTitulo: Icons.edit_rounded,
      // 1.36 H-C1 (136-480): el contenido va en scroll —
      // con el teclado abierto en pantalla corta el
      // diálogo ya no desborda.
      contenido: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1.32 (O2F2, Pieza 4): el monto corregido se
          // teclea con el pad del mostrador; fecha, método
          // y motivo quedan como estaban.
          CampoMontoPad(
            etiqueta: 'Monto (CUP)',
            valor: _montoCtrl.text,
            sufijo: 'CUP',
            onTap: () async {
              final v = await mostrarHojaMontoPad(
                context,
                titulo: 'Monto del pago (CUP)',
                valorInicial: _montoCtrl.text,
                sufijo: 'CUP',
              );
              if (v == null || !mounted) return;
              _montoCtrl.text = v;
              setState(() {});
            },
          ),
          const SizedBox(height: 8),
          // SL-2 G03-9: selector de la casa, no ISO tecleado.
          CampoFecha(
            valor: _fecha,
            limpiable: false,
            etiqueta: 'Fecha',
            onCambio: (f) => setState(() => _fecha = f),
          ),
          const SizedBox(height: 8),
          // 1.36 H-C1 (136-481): la etiqueta va ENCIMA de
          // los chips (en Wrap): la fila fija desbordaba
          // en anchos estrechos o con fuente grande.
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Método',
                style: AppTexto.metadato.copyWith(
                    color: AppColores.textoSecundario(context))),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Efectivo'),
                selected: _metodo == 'efectivo',
                onSelected: (_) => setState(() => _metodo = 'efectivo'),
              ),
              ChoiceChip(
                label: const Text('Transferencia'),
                selected: _metodo == 'transferencia',
                onSelected: (_) => setState(() => _metodo = 'transferencia'),
              ),
            ],
          ),
          // 20×20 T5 · S03-42: sin método guardado, el diálogo
          // lo DICE y ningún chip finge la elección.
          if (_metodo.isEmpty) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Este pago no tiene método guardado: elige uno para continuar.',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.errorTexto(context))),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            controller: _motivoCtrl,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Motivo (obligatorio)',
                border: OutlineInputBorder()),
          ),
          // 1.50 (B2b-17): validación EN LÍNEA — el error se
          // dice en el diálogo, no con un snack tras cerrarlo.
          if (!_montoValido && _montoCtrl.text.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('El monto no es válido.',
                  style: AppTexto.metadato.copyWith(
                      color: AppColores.errorTexto(context))),
            ),
          ],
        ],
        ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // 1.50 (B2b-17): «Continuar» es BotonPrimario de la
        // casa (fuera el ElevatedButton naranja) y solo se
        // activa con monto válido, fecha y motivo.
        BotonPrimario(
            texto: 'Continuar',
            expandido: false,
            onPressed: _valido
                ? () => Navigator.pop(context, {
                      'monto': _montoCtrl.text,
                      'fecha': _fechaIso,
                      'metodo': _metodo,
                      'motivo': _motivoCtrl.text,
                    })
                : null),
      ],
    );
  }

  /// 1.50 (B2b-17): validez en línea del diálogo de editar
  /// pago — el mismo parseo que el llamador aplica después
  /// (parseMontoEditable), fecha elegida y motivo escrito.
  /// 20×20 T5 · S03-42: y método ELEGIDO — si el pago no
  /// traía método, ningún chip nace marcado y Continuar
  /// exige elegirlo expresamente (no se inventa «efectivo»).
  bool get _montoValido {
    final m = parseMontoEditable(_montoCtrl.text);
    return m != null && m > 0;
  }

  bool get _valido =>
      _montoValido &&
      _fecha != null &&
      _motivoCtrl.text.trim().isNotEmpty &&
      _metodo.isNotEmpty;
}

/// 1.30 (Oleada 7, clase B): diálogo de WhatsApp del regalo
/// de cumpleaños con su controlador en el State. La lógica
/// de guardar el teléfono y abrir WhatsApp vive en la
/// ficha y entra por [alAbrir] (false = número inválido:
/// el diálogo avisa y se queda abierto).
class _DialogoWhatsAppRegalo extends StatefulWidget {
  const _DialogoWhatsAppRegalo({
    required this.mensaje,
    required this.telefonoInicial,
    required this.alCopiar,
    required this.alAbrir,
    this.alGuardarTelefono,
    this.conTarjeta = false,
  });
  final String mensaje;
  final String telefonoInicial;
  final VoidCallback alCopiar;
  final Future<bool> Function(String telCrudo) alAbrir;

  /// 20×20 T3 · S03-88: guardar el teléfono corregido
  /// del campo al salir por «tarjeta» o «copiado»
  /// (antes solo lo consumía «Abrir WhatsApp»).
  final Future<void> Function(String telCrudo)? alGuardarTelefono;

  /// CAMPO-G17: ofrecer «Enviar con tarjeta 🎂» — la
  /// felicitación CON su tarjeta póster (imagen + el
  /// mismo texto) por la hoja de compartir del sistema.
  /// ARGON-RESTO-B (B7): el botón NO comparte desde el
  /// diálogo: cierra devolviendo 'tarjeta' y quien abrió
  /// el diálogo ejecuta el compartir DENTRO de su flujo
  /// (con el candado del regalo puesto). Sin la oferta,
  /// el diálogo es el de siempre (solo texto por wa.me).
  final bool conTarjeta;

  @override
  State<_DialogoWhatsAppRegalo> createState() => _DialogoWhatsAppRegaloState();
}

class _DialogoWhatsAppRegaloState extends State<_DialogoWhatsAppRegalo> {
  late final TextEditingController _telCtrl;
  // 20×20 T3 · S03-87: el error de teléfono vive EN el
  // campo (persistente hasta corregir), no en un snack
  // que se va.
  String? _errorTel;

  @override
  void initState() {
    super.initState();
    _telCtrl = TextEditingController(text: widget.telefonoInicial);
  }

  @override
  void dispose() {
    _telCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 1.50 (B2b-17): cáscara DialogoApp de la casa (antes
    // AlertDialog crudo). SOLO cambia la cáscara visual:
    // los retornos ('tarjeta'/'copiado'/'whatsapp') y la
    // lógica de confirmación con guarda NO se tocan.
    return DialogoApp(
      titulo: 'Notificar por WhatsApp',
      iconoTitulo: Icons.chat_rounded,
      contenido: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(widget.mensaje),
            const SizedBox(height: 12),
            TextField(
              controller: _telCtrl,
              keyboardType: TextInputType.phone,
              // S03-87: el campo filtra a dígitos y topa
              // a 8 (el número local; el +53 es prefijo
              // visual), como el resto de capturas de
              // teléfono de la app.
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly
              ],
              maxLength: 8,
              onChanged: (_) {
                if (_errorTel != null) {
                  setState(() => _errorTel = null);
                }
              },
              decoration: InputDecoration(
                labelText: 'Teléfono',
                hintText: 'Ej. 58123456',
                prefixText: '+53 ',
                errorText: _errorTel,
                counterText: '',
              ),
            ),
            // CAMPO-G17: la vía con imagen. La tarjeta se
            // comparte por la hoja del sistema (wa.me no
            // adjunta imágenes); el camino de solo texto
            // («Abrir WhatsApp») queda como alternativa.
            // B7: el botón devuelve la elección ('tarjeta')
            // y el compartir lo ejecuta el flujo del
            // regalo, con su candado puesto.
            if (widget.conTarjeta) ...[
              const SizedBox(height: 12),
              BotonSecundario(
                texto: 'Enviar con tarjeta 🎂',
                icono: Icons.image_rounded,
                // S03-88: antes de salir por tarjeta, el
                // teléfono corregido del campo se guarda
                // igual que por «Abrir WhatsApp».
                accion: () async {
                  await widget.alGuardarTelefono
                      ?.call(_telCtrl.text);
                  if (context.mounted) {
                    Navigator.of(context).pop('tarjeta');
                  }
                },
              ),
            ],
          ],
        ),
      ),
      acciones: [
        TextButton(
          onPressed: () async {
            Clipboard.setData(ClipboardData(text: widget.mensaje));
            // S03-88: copiar tampoco descarta el
            // teléfono corregido del campo.
            await widget.alGuardarTelefono?.call(_telCtrl.text);
            if (context.mounted) {
              Navigator.of(context).pop('copiado');
            }
            widget.alCopiar();
          },
          child: const Text('Copiar mensaje'),
        ),
        BotonPrimario(
          texto: 'Abrir WhatsApp',
          // 1.50 (A6b-27): la acción va por `accion` — el
          // botón pone su guarda de vuelo y un doble toque ya
          // no reentra _abrirWhatsAppRegalo (antes onPressed
          // pelado: dos toques, dos aperturas y dos pops).
          accion: () async {
            final ok = await widget.alAbrir(_telCtrl.text);
            if (!ok) {
              // S03-87: el error queda EN el campo.
              if (context.mounted) {
                setState(() => _errorTel =
                    'Teléfono inválido: 8 dígitos empezando con 5 o 6');
              }
              return;
            }
            if (context.mounted) {
              Navigator.of(context).pop('whatsapp');
            }
          },
          expandido: false,
        ),
      ],
    );
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Notas del cliente»
/// con su controlador en el State (antes vivía en
/// _editarNotas() sin dispose). Devuelve el texto de la
/// nota al Guardar o null si se cancela.
class _DialogoNotasCliente extends StatefulWidget {
  const _DialogoNotasCliente({required this.notasInicial});
  final String notasInicial;

  @override
  State<_DialogoNotasCliente> createState() => _DialogoNotasClienteState();
}

class _DialogoNotasClienteState extends State<_DialogoNotasCliente> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.notasInicial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DialogoApp(
      titulo: 'Notas del cliente',
      iconoTitulo: Icons.note_rounded,
      contenido: TextField(
        controller: _ctrl,
        maxLines: 4,
        decoration: const InputDecoration(
            hintText: 'Ej: lesionado, viene solo mañanas…',
            border: OutlineInputBorder()),
      ),
      acciones: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        // 1.50 (B2b-17): botón de la casa (fuera el
        // ElevatedButton naranja crudo).
        BotonPrimario(
            texto: 'Guardar',
            expandido: false,
            onPressed: () => Navigator.pop(context, _ctrl.text)),
      ],
    );
  }
}

/// 1.30 (Oleada 10, FICHA-01): elegir el suplemento a
/// vender desde la ficha — buscador sobre el catálogo
/// local ya filtrado (con stock, sin eliminados; lo
/// filtra quien llama). StatefulWidget dueño de su
/// controlador, como manda la clase B de la oleada 7.
/// Devuelve la fila elegida o null al cancelar.
class _DialogoElegirSuplemento extends StatefulWidget {
  final List<Map<String, dynamic>> suplementos;
  const _DialogoElegirSuplemento({required this.suplementos});

  @override
  State<_DialogoElegirSuplemento> createState() =>
      _DialogoElegirSuplementoState();
}

class _DialogoElegirSuplementoState
    extends State<_DialogoElegirSuplemento> {
  final _ctrl = TextEditingController();

  // 1.49 (A6b-08): los nombres en minúscula se calculan
  // UNA vez por catálogo (antes toLowerCase por ítem en
  // cada build, es decir, por tecla del buscador).
  List<String>? _nombresMin;

  List<String> get _nombres => _nombresMin ??= [
        for (final x in widget.suplementos)
          '${x['nombre'] ?? ''}'.toLowerCase(),
      ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _ctrl.text.trim().toLowerCase();
    final filtrados = q.isEmpty
        ? widget.suplementos
        : [
            for (var i = 0; i < widget.suplementos.length; i++)
              if (_nombres[i].contains(q)) widget.suplementos[i],
          ];
    return DialogoApp(
      titulo: 'Suplemento a vender',
      iconoTitulo: Icons.medication_rounded,
      // 1.50 (B2b-18): alto ACOTADO, no fijo — con pocos
      // suplementos el diálogo ya no reserva 380 dp vacíos.
      contenido: SizedBox(
        width: double.maxFinite,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            TextField(
              controller: _ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Buscar por nombre…',
                prefixIcon: Icon(Icons.search_rounded),
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
                    horizontal: AppEspacio.md,
                    vertical: AppEspacio.sm),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: filtrados.isEmpty
                  ? Center(
                      // 1.36 H-B1 (136-482): sin catálogo no
                      // es «sin resultados» — se distingue.
                      child: Text(
                          widget.suplementos.isEmpty
                              ? 'Sin suplementos disponibles'
                              : 'Sin resultados para «$q»',
                          textAlign: TextAlign.center),
                    )
                  : ListView.builder(
                      // 1.50 (B2b-18): shrinkWrap dentro del
                      // alto acotado (antes Expanded fijo).
                      shrinkWrap: true,
                      itemCount: filtrados.length,
                      itemBuilder: (_, i) {
                        final x = filtrados[i];
                        final moneda = LocalDb.monedaDe(x);
                        // 1.50 (B2b-18): precio NULO = «Sin
                        // precio», nunca 0 inventado.
                        final precio =
                            (x['precio_oficial'] as num?)
                                ?.toDouble();
                        final stock =
                            (x['stock'] as num?)?.toInt() ?? 0;
                        // 20×20 T5 · S03-93: sin stock o
                        // sin precio el ítem se VE (dice por
                        // qué) pero NO se puede elegir: antes
                        // devolvía el mapa y la venta
                        // avanzaba con un suplemento
                        // invendible.
                        final vendible =
                            stock > 0 && precio != null;
                        return ListTile(
                          enabled: vendible,
                          title: Text('${x['nombre'] ?? ''}'),
                          subtitle: Text(precio == null
                              ? 'Sin precio: no se puede vender'
                              : stock <= 0
                                  ? 'Sin stock'
                                  : 'quedan $stock'),
                          // El precio manda a la derecha, en
                          // negrita, como importe que es.
                          trailing: Text(
                            precio == null
                                ? 'Sin precio'
                                : '${fmtMonto(precio)} $moneda',
                            style: AppTexto.cuerpo.copyWith(
                                fontWeight: FontWeight.bold),
                          ),
                          onTap: vendible
                              ? () => Navigator.pop(context, x)
                              : null,
                        );
                      },
                    ),
            ),
            ],
          ),
        ),
      ),
      acciones: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }
}
