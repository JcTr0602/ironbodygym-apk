/// Elegir una foto de cliente (cámara o galería) y pasarla por el
/// editor de recorte, en UN solo sitio.
///
/// Hasta la 1.28 este flujo vivía copiado en Inscribir y en la ficha,
/// sin try/catch y con el Future descartado en el onPressed: si el
/// plugin de fotos lanzaba (p. ej. `already_active`, cuando una
/// petición anterior quedó colgada porque Android destruyó la
/// actividad del selector sin entregar resultado) o el Future nunca
/// se completaba, el toque moría en silencio — ni cámara, ni
/// galería, ni editor (fallo de campo 2026-11-07). Aquí:
///
/// - Antes de pedir una foto nueva se llama a
///   `retrieveLostData()`: es la vía del plugin para cerrar/recuperar
///   una petición interrumpida. Si trae una foto recuperada, el
///   flujo continúa con ELLA (comportamiento natural del plugin:
///   es la foto que el usuario acababa de elegir cuando la app
///   murió). Si trae un error de datos perdidos, el propio plugin
///   ya limpió su estado al entregar la respuesta: se registra y se
///   sigue con una petición nueva.
/// - Todo el flujo va en try/catch: cualquier excepción muestra un
///   SnackBar visible en lenguaje llano y queda en AppLog. Nunca
///   más un toque sin respuesta.
/// - Guarda anti-doble-toque: mientras un flujo está en curso, los
///   toques extra se ignoran (una segunda petición simultánea es
///   justo lo que produce `already_active`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import '../sis_admin.dart';
import '../tiempo.dart';
import 'componentes.dart';
import 'editor_foto.dart';

/// Seam de test: sustituye la llamada real al selector de fotos.
typedef SelectorFoto = Future<XFile?> Function(ImageSource origen);

/// Seam de test: sustituye la recuperación de datos perdidos.
typedef RecuperadorFotoPerdida = Future<LostDataResponse> Function();

bool _elegirFotoEnCurso = false;

/// 1.34 (G-1): lectura pública de la guarda global. El
/// llamador que recibe un null puede así distinguir «el
/// usuario canceló» o «fallo ya anunciado por el helper»
/// (la guarda viene LIBRE al volver) de «otro flujo de
/// foto sigue en curso» (la guarda sigue TOMADA al
/// volver) y avisar en vez de morir en silencio.
bool get elegirFotoEnCurso => _elegirFotoEnCurso;

// ---------------------------------------------------------------------------
// 1.32 (H-B6-1 + Compuerta 5 de Argón): contexto persistente
// de la petición de foto y gancho de rehidratación.
// ---------------------------------------------------------------------------

const _kFotoCtxFlujo = 'foto_ctx_flujo_v1';
const _kFotoCtxEntidad = 'foto_ctx_entidad_v1';
// 1.50 (A6b-32): clave ÚNICA del contexto (JSON con flujo y
// entidad): una sola escritura atómica en vez de dos claves
// que podían quedar a medias si el proceso moría entre
// ambas. Las claves legadas se leen como respaldo y se
// borran al limpiar.
const _kFotoCtxUnico = 'foto_ctx_unico_v2';

/// El contexto de una petición de foto en curso: QUÉ flujo
/// la pidió y para QUÉ entidad. Se persiste ANTES de abrir
/// el plugin: si Android mata la actividad (y el proceso)
/// con la cámara abierta, el contexto sobrevive en disco y
/// el gancho de rehidratación sabe a quién pertenece la
/// foto recuperada, en vez de inyectarla en silencio en el
/// siguiente toque de cualquier pantalla.
class ContextoFotoPendiente {
  final String flujo;
  final String? entidadId;

  const ContextoFotoPendiente({required this.flujo, this.entidadId});
}

/// Persiste el contexto de la petición que va a abrirse.
/// Nunca lanza: un fallo de preferencias no puede romper
/// el flujo de foto.
Future<void> registrarContextoFoto({
  required String flujo,
  String? entidadId,
}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    // 1.50 (A6b-32): UNA sola escritura con todo el contexto.
    await prefs.setString(
        _kFotoCtxUnico,
        jsonEncode({
          'flujo': flujo,
          'entidad': (entidadId == null || entidadId.isEmpty)
              ? null
              : entidadId,
        }));
    // Las claves legadas ya no mandan: fuera para que una
    // lectura vieja no resucite un contexto anterior.
    await prefs.remove(_kFotoCtxFlujo);
    await prefs.remove(_kFotoCtxEntidad);
  } catch (e) {
    AppLog.aviso('foto_elegir', 'contexto_registrar_fallo', d: '$e');
  }
}

/// El contexto persistido, o null si no hay petición
/// pendiente registrada. Nunca lanza.
Future<ContextoFotoPendiente?> leerContextoFoto() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    // 1.50 (A6b-32): primero la clave única; las legadas
    // solo como respaldo de contextos escritos por versiones
    // anteriores.
    final unico = prefs.getString(_kFotoCtxUnico);
    if (unico != null && unico.isNotEmpty) {
      try {
        final m = jsonDecode(unico) as Map<String, dynamic>;
        final flujo = ('${m['flujo'] ?? ''}').trim();
        if (flujo.isEmpty) return null;
        final entidad = m['entidad'] as String?;
        return ContextoFotoPendiente(
          flujo: flujo,
          entidadId:
              (entidad == null || entidad.isEmpty) ? null : entidad,
        );
      } catch (_) {
        // JSON corrupto: se cae a las claves legadas.
      }
    }
    final flujo = (prefs.getString(_kFotoCtxFlujo) ?? '').trim();
    if (flujo.isEmpty) return null;
    final entidad = prefs.getString(_kFotoCtxEntidad);
    return ContextoFotoPendiente(
      flujo: flujo,
      entidadId: (entidad == null || entidad.isEmpty) ? null : entidad,
    );
  } catch (_) {
    return null;
  }
}

/// Borra el contexto persistido. Nunca lanza.
Future<void> limpiarContextoFoto() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kFotoCtxUnico);
    await prefs.remove(_kFotoCtxFlujo);
    await prefs.remove(_kFotoCtxEntidad);
  } catch (_) {}
}

/// Lo que el gancho de rehidratación entrega: la foto
/// recuperada y el contexto de la petición que la pidió
/// (null si la petición no registró contexto — flujos aún
/// no cableados: la cáscara decide qué ofrecer).
class FotoRecuperadaArranque {
  final XFile archivo;
  final ContextoFotoPendiente? contexto;

  const FotoRecuperadaArranque({required this.archivo, this.contexto});
}

/// 1.32 (H-B6-1): gancho de REHIDRATACIÓN — consulta
/// `retrieveLostData()` al recrearse la app, no solo al
/// iniciar la siguiente petición. Si Android mató la
/// actividad con la cámara abierta, la foto estaba
/// esperando en el plugin y NINGUNA pantalla la recogía:
/// aparecía inyectada sin explicación en el siguiente
/// toque (el fallo de campo 2026-11-07, en su segunda
/// cara). Devuelve la foto con su contexto persistido y
/// limpia el contexto; sin foto, limpia un contexto
/// rancio (su petición ya no existe) y devuelve null.
///
/// PUNTO DE ENGANCHE (lo cablea el escalón del rediseño,
/// no esta pieza): la cáscara raíz de los 4 Pilares lo
/// llamará en su `initState` tras el primer frame y
/// encaminará [FotoRecuperadaArranque.archivo] al flujo
/// nombrado en [FotoRecuperadaArranque.contexto]
/// (`ficha_cliente` con su entidad, `inscribir`, …),
/// ofreciéndola al usuario como «foto recuperada» para
/// que la acepte o la descarte — nunca aplicarla en
/// silencio. Respeta la guarda global: si un flujo está
/// en curso, no roba sus datos perdidos (devuelve null).
Future<FotoRecuperadaArranque?> consultarFotoRecuperadaAlRehidratar({
  RecuperadorFotoPerdida? recuperador,
}) async {
  if (_elegirFotoEnCurso) return null;
  try {
    final perdida = await (recuperador ??
        () => ImagePicker().retrieveLostData())();
    if (perdida.exception != null) {
      AppLog.aviso('foto_elegir', 'rehidratar_datos_con_error',
          d: '${perdida.exception}');
    }
    final foto = perdida.file;
    if (foto == null) {
      await limpiarContextoFoto();
      return null;
    }
    final contexto = await leerContextoFoto();
    await limpiarContextoFoto();
    return FotoRecuperadaArranque(archivo: foto, contexto: contexto);
  } catch (e, stack) {
    AppLog.error('foto_elegir', 'rehidratar_foto_fallo',
        d: '$e', stack: stack);
    return null;
  }
}

/// Abre el selector (o recupera la foto de una petición
/// interrumpida), copia la elegida a documentos propios, la pasa
/// por el editor y devuelve el archivo EDITADO listo para usar.
///
/// Devuelve null si el usuario cancela (silencio correcto: sin
/// SnackBar ni cambios) o si algo falló (con SnackBar visible y
/// registro en AppLog). Del archivo devuelto es dueño el llamador.
Future<File?> elegirFotoEditada(
  BuildContext context,
  ImageSource origen, {
  SelectorFoto? selector,
  RecuperadorFotoPerdida? recuperador,
  // 1.32 (Compuerta 5): el contexto de la petición, para
  // el gancho de rehidratación si el proceso muere con el
  // selector abierto (ver ContextoFotoPendiente).
  String? flujoFoto,
  String? entidadIdFoto,
}) async {
  if (_elegirFotoEnCurso) {
    // 1.34 (G-1): el bloqueo deja registro (antes, null
    // mudo sin rastro) y el llamador avisa si la guarda
    // sigue tomada al volver (ver elegirFotoEnCurso).
    AppLog.aviso('foto_elegir', 'peticion_bloqueada_en_curso',
        d: 'elegirFotoEditada: otro flujo de foto en curso');
    return null;
  }
  _elegirFotoEnCurso = true;
  // 1.39 (Argón M2-02): el contexto NUEVO ya NO se registra
  // aquí: registrarlo antes de retrieveLostData sobrescribía
  // el de la petición interrumpida y la guarda
  // fotoRecuperadaEsDeEsteFlujo leía lo recién escrito
  // (siempre «es de este flujo»: código muerto, y la foto
  // del cliente A podía caer en el B). El registro va
  // dentro de _elegirFotoFlujo, justo antes del selector.
  try {
    return await _elegirFotoFlujo(
      context,
      origen,
      selector: selector,
      recuperador: recuperador,
      flujoFoto: flujoFoto,
      entidadIdFoto: entidadIdFoto,
    );
  } finally {
    // 1.50 (A6b-32): el contexto se limpia ANTES de soltar
    // la guarda — al revés, otro flujo podía registrar el
    // suyo en la ventana y esta limpieza lo borraba.
    if (flujoFoto != null) await limpiarContextoFoto();
    // El flujo terminó con el proceso VIVO: el contexto
    // ya no hace falta. Si el proceso hubiera muerto a
    // mitad, este finally no corre y el contexto sobrevive
    // para el gancho de rehidratación.
    _elegirFotoEnCurso = false;
  }
}

Future<XFile?> _selectorReal(ImageSource origen) => ImagePicker().pickImage(
      source: origen,
      maxWidth: 800,
      maxHeight: 800,
      imageQuality: 75,
    ); // Compresión obligatoria para Cuba.

/// 1.49 (A6b-12): el preámbulo de datos perdidos, UNA sola
/// vez para elegirFotoSegura y _elegirFotoFlujo (antes
/// duplicado casi literal en ambos): retrieveLostData con
/// su registro de excepción, la aceptación fail-closed de
/// la recuperada (P-GES-83) y el descarte con registro si
/// era de otro flujo. Devuelve la foto SOLO si se acepta;
/// quien llama decide qué hace con ella y con la petición
/// nueva que sigue cuando no hay aceptada.
Future<XFile?> _fotoPerdidaAceptada({
  RecuperadorFotoPerdida? recuperador,
  String? flujoFoto,
  String? entidadIdFoto,
}) async {
  final perdida = await (recuperador ??
      () => ImagePicker().retrieveLostData())();
  if (perdida.exception != null) {
    AppLog.aviso('foto_elegir', 'datos_perdidos_con_error',
        d: '${perdida.exception}');
  }
  if (fotoRecuperadaAceptable(
      validacionOk: perdida.file != null &&
          await fotoRecuperadaEsDeEsteFlujo(
              flujoFoto, entidadIdFoto))) {
    return perdida.file;
  }
  if (perdida.file != null) {
    AppLog.aviso('foto_elegir', 'foto_recuperada_otro_flujo',
        d: 'flujo=$flujoFoto entidad=$entidadIdFoto');
  }
  return null;
}

/// (Cierre §17, auditoría ×10) La misma red de seguridad de
/// [elegirFotoEditada] SIN el editor de recorte ni la copia a
/// documentos: para los flujos que solo necesitan la foto
/// elegida tal cual (foto de un suplemento, comprobante de
/// una transferencia, imagen de GymPedia, foto de un usuario,
/// evidencia de una incidencia). Comparte la guarda global
/// con la editada: el plugin es único y un flujo en curso
/// bloquea a los demás (ese bloqueo es justo lo que evita el
/// `already_active`).
///
/// Devuelve la foto elegida o la recuperada de una petición
/// interrumpida; null si el usuario cancela (silencio
/// correcto) o si algo falló (con SnackBar visible en
/// lenguaje llano y registro en AppLog). Nunca lanza.
/// A10-15·j: elegir + comprimir la imagen de un editor de
/// contenido (Guía y GymPedia comparten selector seguro,
/// tope 1024 y compresión webp 1024/q82): devuelve los
/// bytes y si la salida fue cancelación (silencio) o
/// compresión fallida (bytes null con aviso del editor) —
/// cada editor conserva sus avisos y su guardado local.
Future<({Uint8List? bytes, bool cancelada})>
    elegirYComprimirFotoContenido(BuildContext context) async {
  final img = await elegirFotoSegura(
    context,
    origen: ImageSource.gallery,
    maxWidth: 1024,
    maxHeight: 1024,
  );
  if (img == null) return (bytes: null, cancelada: true);
  final bytes = await FlutterImageCompress.compressWithFile(
    img.path,
    minWidth: 1024,
    minHeight: 1024,
    quality: 82,
    format: CompressFormat.webp,
  );
  return (bytes: bytes, cancelada: false);
}

Future<XFile?> elegirFotoSegura(
  BuildContext context, {
  required ImageSource origen,
  // FOTO-IMPL-7 (adjudicación §2, Hydrogen 1.3): cotas POR
  // DEFECTO — ningún flujo futuro hereda una foto de cámara
  // sin acotar por olvido del llamador (hoy el comprobante
  // de pago entraba sin ninguna cota; los flujos actuales
  // re-comprimen después, pero el defecto era de la firma).
  // Un llamador puede seguir pidiendo las suyas.
  double? maxWidth = 1280,
  double? maxHeight = 1280,
  int? imageQuality = 80,
  SelectorFoto? selector,
  RecuperadorFotoPerdida? recuperador,
  // 1.32 (Compuerta 5): el contexto de la petición, para
  // el gancho de rehidratación si el proceso muere con el
  // selector abierto (ver ContextoFotoPendiente).
  String? flujoFoto,
  String? entidadIdFoto,
}) async {
  if (_elegirFotoEnCurso) {
    // 1.34 (G-1): mismo registro que en elegirFotoEditada.
    AppLog.aviso('foto_elegir', 'peticion_bloqueada_en_curso',
        d: 'elegirFotoSegura: otro flujo de foto en curso');
    return null;
  }
  _elegirFotoEnCurso = true;
  // 1.39 (Argón M2-02): sin registro temprano del contexto
  // (ver elegirFotoEditada): la guarda valida contra el
  // contexto GUARDADO de la petición interrumpida, y el
  // contexto nuevo se registra justo antes del selector.
  try {
    try {
      // Datos perdidos primero (preámbulo compartido
      // _fotoPerdidaAceptada, A6b-12): recupera la foto de
      // una petición interrumpida y limpia el estado
      // colgado del plugin (el que mataba en silencio todo
      // toque posterior — fallo de campo 2026-11-07).
      final recuperadaFoto = await _fotoPerdidaAceptada(
        recuperador: recuperador,
        flujoFoto: flujoFoto,
        entidadIdFoto: entidadIdFoto,
      );
      if (recuperadaFoto != null) {
        // 1.32 (H-B6-1): la foto recuperada se ANUNCIA —
        // antes volvía en silencio y el usuario veía una
        // foto «de la nada» en un flujo que acababa de
        // tocar por otro motivo.
        if (context.mounted) {
          mostrarSnack(
            context,
            'Se recuperó la foto de la petición interrumpida.',
            significado: SignificadoChip.info,
          );
        }
        return recuperadaFoto;
      }
      // El contexto de ESTA petición se persiste solo
      // ahora, justo antes de abrir el selector.
      if (flujoFoto != null) {
        await registrarContextoFoto(
            flujo: flujoFoto, entidadId: entidadIdFoto);
      }
      return await (selector ??
          (o) => ImagePicker().pickImage(
                source: o,
                maxWidth: maxWidth,
                maxHeight: maxHeight,
                imageQuality: imageQuality,
              ))(origen);
    } on PlatformException catch (e, stack) {
      AppLog.error('foto_elegir', 'abrir_foto_segura_fallo',
          d: '$e', stack: stack);
      if (context.mounted) {
        mostrarSnack(
          context,
          e.code == 'already_active'
              // 136-550: sin pedir cerrar la app: esperar y
              // reintentar basta (el selector anterior sigue
              // cerrándose en segundo plano).
              ? 'No se pudo abrir la foto. Espera un momento '
                  'y reinténtalo.'
              : 'No se pudo abrir la foto. Inténtalo de nuevo.',
          significado: SignificadoChip.error,
        );
      }
      return null;
    } catch (e, stack) {
      AppLog.error('foto_elegir', 'abrir_foto_segura_fallo',
          d: '$e', stack: stack);
      if (context.mounted) {
        mostrarSnack(
          context,
          'No se pudo abrir la foto. Inténtalo de nuevo.',
          significado: SignificadoChip.error,
        );
      }
      return null;
    }
  } finally {
    // 1.50 (A6b-32): limpiar ANTES de soltar la guarda.
    if (flujoFoto != null) await limpiarContextoFoto();
    // Con el proceso vivo, el contexto de la petición ya
    // no hace falta (si hubiera muerto a mitad, este
    // finally no corre y lo recoge el gancho).
    _elegirFotoEnCurso = false;
  }
}

/// 1.36 H-C1 (136-549): ¿la foto recuperada pertenece a
/// ESTE flujo/entidad? El contexto guardado al abrir el
/// selector manda: si la petición interrumpida era de
/// OTRO flujo u OTRA entidad, su foto no se cuela en
/// este. Sin flujo declarado no hay contra qué validar y
/// se acepta (flujos legados).
/// 1.50 (A6b-33): con flujo DECLARADO y contexto AUSENTE
/// ya no se acepta (fail-open): sin contexto no se puede
/// probar que la foto sea de este flujo — el mismo
/// fail-closed de fotoRecuperadaAceptable (P-GES-83). Se
/// pierde la recuperación solo si el contexto no llegó a
/// persistirse; nunca se cruza una foto de otro flujo.
Future<bool> fotoRecuperadaEsDeEsteFlujo(
    String? flujoFoto, String? entidadIdFoto) async {
  if (flujoFoto == null) return true;
  final ctx = await leerContextoFoto();
  if (ctx == null) return false;
  if (ctx.flujo != flujoFoto) return false;
  if (ctx.entidadId != null &&
      entidadIdFoto != null &&
      ctx.entidadId != entidadIdFoto) {
    return false;
  }
  return true;
}

Future<File?> _elegirFotoFlujo(
  BuildContext context,
  ImageSource origen, {
  SelectorFoto? selector,
  RecuperadorFotoPerdida? recuperador,
  String? flujoFoto,
  String? entidadIdFoto,
}) async {
  File? destino;
  try {
    // 1) Datos perdidos primero: recupera la foto de una petición
    // interrumpida (y de paso limpia el estado colgado del plugin
    // que hacía fallar todo toque posterior con already_active).
    XFile? elegida;
    // Preámbulo compartido (A6b-12): retrieveLostData,
    // su registro y la aceptación fail-closed (P-GES-83).
    final perdidaAceptada = await _fotoPerdidaAceptada(
      recuperador: recuperador,
      flujoFoto: flujoFoto,
      entidadIdFoto: entidadIdFoto,
    );
    // 1.32 (H-B6-1): si la foto viene de la recuperación,
    // se anuncia al entregar el resultado (ver el aviso
    // tras el editor): que no entre «de la nada».
    var recuperada = false;
    if (perdidaAceptada != null) {
      elegida = perdidaAceptada;
      recuperada = true;
    } else {
      // 2) Petición nueva al selector. 1.39 (Argón M2-02):
      // el contexto de ESTA petición se persiste SOLO
      // ahora, justo antes de abrir el selector — la
      // validación de la recuperada ya leyó el contexto
      // guardado de la petición interrumpida.
      if (flujoFoto != null) {
        await registrarContextoFoto(
            flujo: flujoFoto, entidadId: entidadIdFoto);
      }
      elegida = await (selector ?? _selectorReal)(origen);
    }
    if (elegida == null) return null; // cancelación: sin cambios

    // 3) Copia a almacenamiento propio (el temporal del picker
    // puede borrarse).
    // P-GES-83: nombre ÚNICO de copia gestionada — lleva el
    // id de la fila/flujo y un sufijo de intento: dos filas
    // nunca comparten nombre destino ni se sobrescriben.
    final dir = await getApplicationDocumentsDirectory();
    destino = File('${dir.path}/${nombreCopiaGestionada(
      filaId: entidadIdFoto ?? flujoFoto ?? 'sin_flujo',
      extension: '.jpg',
      sufijoUnico: '${ahoraHabana().millisecondsSinceEpoch}',
    )}');
    await File(elegida.path).copy(destino.path);
    if (!context.mounted) {
      await _borrar(destino);
      return null;
    }

    // 4) Editor de recorte, como siempre.
    final editada = await mostrarEditorFoto(context, destino);
    if (editada == null) {
      // Usuario canceló en el editor: se borra la copia temporal.
      await _borrar(destino);
      return null;
    }
    if (editada.path != destino.path) {
      // El editor devolvió otro archivo: la copia sobra.
      await _borrar(destino);
    }
    if (!context.mounted) {
      // La pantalla se cerró con el editor abierto: el resultado
      // no tiene dueño; no dejar huérfanos.
      await _borrar(editada);
      return null;
    }
    if (recuperada) {
      // 1.32 (H-B6-1): el aviso va AQUÍ, con el resultado
      // ya en la mano: durante el editor la barra quedaría
      // detrás del modal y expiraría sin verse. Si el
      // usuario canceló en el editor, no hay aviso (él
      // mismo descartó la foto).
      mostrarSnack(
        context,
        'Se recuperó la foto de la petición interrumpida.',
        significado: SignificadoChip.info,
      );
    }
    return editada;
  } on PlatformException catch (e, stack) {
    if (destino != null) await _borrar(destino);
    AppLog.error('foto_elegir', 'abrir_foto_fallo',
        d: '$e', stack: stack);
    if (context.mounted) {
      mostrarSnack(
        context,
        e.code == 'already_active'
            // 136-550: espera y reintenta, sin cerrar la app.
            ? 'No se pudo abrir la foto. Espera un momento y '
                'reinténtalo.'
            : 'No se pudo abrir la foto. Inténtalo de nuevo.',
        significado: SignificadoChip.error,
      );
    }
    return null;
  } catch (e, stack) {
    if (destino != null) await _borrar(destino);
    AppLog.error('foto_elegir', 'abrir_foto_fallo',
        d: '$e', stack: stack);
    if (context.mounted) {
      mostrarSnack(
        context,
        'No se pudo abrir la foto. Inténtalo de nuevo.',
        significado: SignificadoChip.error,
      );
    }
    return null;
  }
}

Future<void> _borrar(File f) async {
  try {
    await f.delete();
  } catch (_) {}
}

/// Auditoría Definitiva (B-14): copia una foto recién elegida a
/// un directorio GESTIONADO de documentos y devuelve su ruta.
///
/// El selector devuelve rutas de la caché temporal, que
/// Android purga cuando quiere: guardar esa ruta tal cual en
/// una fila pendiente (incidencias_fotos.local_path) dejaba la
/// fila apuntando a un archivo inexistente y la subida la
/// marcaba 'error' en silencio — la foto de evidencia o de
/// resolución se perdía sin que nadie lo viera. Es el mismo
/// patrón que comprobantes aplica al adjuntar (copiar primero,
/// guardar la copia). Lanza StateError si el origen ya no
/// existe o está vacío: el llamador avisa y NO crea la fila.
Future<String> copiarFotoGestionada({
  required String subdirectorio,
  required String nombreBase,
  required String rutaOrigen,
}) async {
  final origen = File(rutaOrigen);
  if (!await origen.exists() || await origen.length() == 0) {
    throw StateError('la foto elegida ya no está disponible');
  }
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory('${docs.path}/$subdirectorio');
  if (!await dir.exists()) await dir.create(recursive: true);
  var ext = rutaOrigen.contains('.')
      ? rutaOrigen.substring(rutaOrigen.lastIndexOf('.'))
      : '.jpg';
  if (ext.length > 6 || ext.contains('/') || ext.contains('\\')) {
    ext = '.jpg';
  }
  final destino = File('${dir.path}/$nombreBase$ext');
  await origen.copy(destino.path);
  return destino.path;
}
