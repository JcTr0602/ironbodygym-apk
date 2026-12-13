/// 1.25 T86: la identidad del entrenador es su
/// telegram_id, no su nombre visible. Dos personas con
/// el mismo nombre ya no mezclan datos y un cambio de
/// nombre no parte el historial: las filas que traen
/// telegram_user_id se atribuyen por ID; el nombre solo
/// manda en las filas viejas que no lo traen.
library;

import 'dart:convert';

import 'localdb.dart';

/// Nombre visible de una fila (el criterio de siempre:
/// registrado_por_nombre, con registrado_por de
/// respaldo). PURO.
String nombreEntrenadorDeFila(Map<String, dynamic> fila) {
  final n = '${fila['registrado_por_nombre'] ?? ''}'.trim();
  if (n.isNotEmpty) return n;
  final alt = '${fila['registrado_por'] ?? ''}'.trim();
  return alt.isEmpty ? 'Desconocido' : alt;
}

/// Clave de agrupación por identidad: 'tid:<id>' si la
/// fila trae telegram_user_id (o si su nombre resuelve
/// a uno en [tidPorNombre]); si no, 'nom:<nombre
/// normalizado>'. PURO.
String claveIdentidadEntrenador(
  Map<String, dynamic> fila, {
  Map<String, int> tidPorNombre = const {},
}) {
  var tid = LocalDb.normalizarTelegramId(fila['telegram_user_id']);
  tid ??= tidPorNombre[
      nombreEntrenadorDeFila(fila).trim().toLowerCase()];
  if (tid != null) return 'tid:$tid';
  return 'nom:${nombreEntrenadorDeFila(fila).trim().toLowerCase()}';
}

/// 1.50 A9b-22 (PURO): los nombres visibles compartidos
/// por DOS o más entrenadores del canon — atribuir una
/// fila sin ID por uno de esos nombres es adivinar.
Set<String> nombresAmbiguosEntrenadores(
    Map<int, String> canonPorTid) {
  final vistos = <String>{};
  final ambiguos = <String>{};
  for (final nombre in canonPorTid.values) {
    final clave = nombre.trim().toLowerCase();
    if (clave.isEmpty) continue;
    if (!vistos.add(clave)) ambiguos.add(clave);
  }
  return ambiguos;
}

/// 1.50 A9b-22: atribución de una fila a un entrenador.
enum AtribucionFilaEntrenador { propia, ajena, ambigua }

/// 1.50 A9b-22 (PURO): clasifica la fila — por ID manda
/// el ID; sin ID, el nombre solo atribuye si NO es
/// ambiguo (compartido): la ambigua no es de nadie en lo
/// personal y va a la bolsa agregada ambiguo/legacy.
AtribucionFilaEntrenador clasificarFilaEntrenador(
  Map<String, dynamic> fila, {
  required int? telegramId,
  required String nombre,
  required Set<String> nombresAmbiguos,
}) {
  if (telegramId != null) {
    final t =
        LocalDb.normalizarTelegramId(fila['telegram_user_id']);
    if (t != null) {
      return t == telegramId
          ? AtribucionFilaEntrenador.propia
          : AtribucionFilaEntrenador.ajena;
    }
  }
  final clave =
      nombreEntrenadorDeFila(fila).trim().toLowerCase();
  if (clave != nombre.trim().toLowerCase()) {
    return AtribucionFilaEntrenador.ajena;
  }
  return nombresAmbiguos.contains(clave)
      ? AtribucionFilaEntrenador.ambigua
      : AtribucionFilaEntrenador.propia;
}

/// ¿La fila es de ESTE entrenador? Por ID cuando la
/// fila trae telegram_user_id y conocemos el suyo; por
/// nombre en caso contrario (filas viejas sin ID).
/// PURO.
bool filaEsDelEntrenador(
  Map<String, dynamic> fila, {
  required int? telegramId,
  required String nombre,
}) {
  if (telegramId != null) {
    final t =
        LocalDb.normalizarTelegramId(fila['telegram_user_id']);
    if (t != null) return t == telegramId;
  }
  return nombreEntrenadorDeFila(fila).trim().toLowerCase() ==
      nombre.trim().toLowerCase();
}

/// 1.25 T101, PURO: resuelve el entrenador de
/// entrenadores_autorizados contra usuarios_apk por el
/// username (la parte local del correo): devuelve su
/// nombre REAL y su telegram_id, o null si el username
/// no está en la meta. Acaba con el «nombre» fabricado
/// desde el correo (T37/F5-21) donde sí hay identidad.
({String nombre, int telegramId})? identidadPorEmail(
  String email,
  List<Map<String, dynamic>> usuarios,
) {
  final username =
      email.split('@').first.trim().toLowerCase();
  if (username.isEmpty) return null;
  for (final m in usuarios) {
    if ('${m['username'] ?? ''}'.trim().toLowerCase() !=
        username) {
      continue;
    }
    final tid = LocalDb.normalizarTelegramId(m['telegram_id']);
    final nombre = '${m['nombre'] ?? ''}'.trim();
    if (tid == null || nombre.isEmpty) return null;
    return (nombre: nombre, telegramId: tid);
  }
  return null;
}

/// La meta usuarios_apk decodificada (lista de mapas).
/// 1.49 (A9b-07): decodificación ÚNICA de la meta, en dos
/// modos: tolerante (salta las filas que no son mapa: el
/// de [usuariosApk]) y estricto (cualquier fila rara o
/// JSON que no sea lista LANZA: el de la foto de nómina,
/// que debe señalar el fallo en vez de degradar).
List<Map<String, dynamic>> decodificarUsuariosApk(String? raw,
    {bool estricto = false}) {
  if (raw == null || raw.isEmpty) return const [];
  final dec = jsonDecode(raw);
  if (estricto) {
    return [
      for (final u in dec as List)
        Map<String, dynamic>.from(u as Map),
    ];
  }
  if (dec is! List) return const [];
  // 1.28 (M5-A5/R3M5-H06): degradación FILA a fila —
  // un elemento que no sea mapa se salta; antes, el
  // cast reventaba y el catch global devolvía la
  // lista ENTERA vacía (todos los entrenadores sin
  // nombre ni telegram para la pantalla que leyera).
  return [
    for (final u in dec)
      if (u is Map) Map<String, dynamic>.from(u),
  ];
}

Future<List<Map<String, dynamic>>> usuariosApk() async {
  try {
    return decodificarUsuariosApk(
        await LocalDb.instance.getMeta('usuarios_apk'));
  } catch (_) {
    return const [];
  }
}

/// Como [usuariosApk] pero SIN red de seguridad: un fallo
/// de lectura o de parseo se propaga (la ausencia de la
/// meta sigue devolviendo lista vacía). Para llamadores
/// que deben SEÑALAR el fallo (la foto de nómina, M5-02).
Future<List<Map<String, dynamic>>> usuariosApkEstricto() async {
  return decodificarUsuariosApk(
      await LocalDb.instance.getMeta('usuarios_apk'),
      estricto: true);
}

/// telegram_id → nombre visible canónico, desde el
/// meta usuarios_apk.
Future<Map<int, String>> nombresCanonEntrenadores() async {
  // 1.49 (A9b-07): sobre la decodificación compartida de
  // [usuariosApk] (antes re-decodificaba la meta entera).
  final out = <int, String>{};
  for (final m in await usuariosApk()) {
    final tid = LocalDb.normalizarTelegramId(m['telegram_id']);
    final nom = '${m['nombre'] ?? ''}'.trim();
    if (tid != null && nom.isNotEmpty) out[tid] = nom;
  }
  return out;
}

/// telegram_id → posición en la lista canónica de
/// entrenadores (el orden del directorio tal como lo guarda
/// el servidor: el dueño primero). Es el índice que consume
/// AppColores.colorEntrenador (1.29, D-11): la asignación es
/// POR POSICIÓN en esta lista, nunca por nombre escrito en
/// código, y es la misma en todos los teléfonos porque el
/// orden lo fija el servidor.
Future<Map<int, int>> indicesEntrenadores() async {
  final lista = await usuariosApk();
  final out = <int, int>{};
  var i = 0;
  for (final u in lista) {
    final tid = LocalDb.normalizarTelegramId(u['telegram_id']);
    if (tid != null && !out.containsKey(tid)) out[tid] = i++;
  }
  return out;
}

/// Nombre normalizado → telegram_id (para atribuir por
/// ID también las filas sin telegram_user_id cuyo
/// nombre sí resuelve a un usuario APK).
Future<Map<String, int>> tidPorNombreEntrenador() async {
  final canon = await nombresCanonEntrenadores();
  // F1E-01: un nombre visible compartido por DOS
  // entrenadores es ambiguo: NO entra en el mapa (antes
  // colapsaba al último y las filas viejas sin
  // telegram_user_id se acreditaban al superviviente).
  // Sin entrada, claveIdentidadEntrenador cae a la clave
  // 'nom:' y la fila no se atribuye a ningún tid.
  final ambiguos = nombresAmbiguosEntrenadores(canon);
  return {
    for (final e in canon.entries)
      if (!ambiguos.contains(e.value.trim().toLowerCase()))
        e.value.trim().toLowerCase(): e.key,
  };
}

/// El telegram_id de un entrenador por su nombre
/// visible, desde usuarios_apk (null si no resuelve).
Future<int?> telegramIdDeEntrenador(String nombre) async {
  final mapa = await tidPorNombreEntrenador();
  return mapa[nombre.trim().toLowerCase()];
}
