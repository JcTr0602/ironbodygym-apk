/// Plantillas de mensajes G1 (Bloque 2 NÚCLEO, 1.10.0, Argón
/// AMARILLO ajuste 6).
///
/// Lista BLANCA estricta de variables (del propio cliente, nada más):
/// nombre, fecha_vencimiento, monto_a_pagar_vigente, dias_restantes,
/// folio_recibo.
///
/// PROHIBIDO inyectar (aunque vengan en el mapa de datos): motivo de
/// la especial, otorgado_por, notas internas, comparativas contra la
/// tarifa estándar («te ahorras X»), datos de terceros, balances.
/// Las variables prohibidas que aparezcan en el cuerpo quedan
/// LITERALES (sin sustituir) y se reportan en [bloqueadas]: nunca se
/// filtra un dato interno a un mensaje que sale del teléfono.
///
/// Aviso de frescura: si el teléfono lleva > 2 h sin sincronizar o
/// tiene ops en cola, el modal muestra (sin bloquear):
/// «⚠️ Última sync hace X h. Confirma si el cliente ya pagó en el
/// turno antes de enviar».
library;

import 'package:uuid/uuid.dart';

import 'localdb.dart';
import 'tiempo.dart';

/// Variables permitidas en plantillas. Cualquier otra {{var}} no se
/// sustituye jamás.
final _reVariablePlantilla = RegExp(
    r'\{\{\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*\}\}|\{\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*\}');
final _reFolioRecibo =
    RegExp(r'\{\{\s*folio_recibo\s*\}\}|\{\s*folio_recibo\s*\}');

const kVariablesPlantilla = {
  'nombre',
  'fecha_vencimiento',
  'monto_a_pagar_vigente',
  'dias_restantes',
  'folio_recibo',
};

class PlantillaRender {
  /// Texto con las variables blancas sustituidas.
  final String texto;

  /// Variables prohibidas encontradas en el cuerpo (quedaron
  /// literales, sin sustituir).
  final List<String> bloqueadas;

  /// A10-21·b: variables PERMITIDAS cuyo dato no venía en
  /// el mapa (quedaron literales): también bloquean el
  /// envío — el placeholder roto no va al WhatsApp del
  /// cliente.
  final List<String> sinDato;

  const PlantillaRender(this.texto, this.bloqueadas,
      [this.sinDato = const []]);
}

/// Render puro y testeable. [datos] puede traer claves prohibidas:
/// se ignoran (no se sustituyen y se reportan si aparecen en el
/// cuerpo).
///
/// 1.25 T42: se aceptan las DOS sintaxis — {{variable}} (la de
/// esta pantalla) y {variable} (la de Campañas). Antes, una
/// plantilla copiada de un sistema al otro llegaba al cliente
/// con la variable LITERAL (o como {Ana} con llaves, al
/// sustituir la simple dentro de la doble). La lista blanca
/// manda igual: lo no permitido queda literal y se reporta.
PlantillaRender renderPlantilla(
    String cuerpo, Map<String, String> datos) {
  final bloqueadas = <String>[];
  final sinDato = <String>[];
  String sustituir(Match m) {
    final v = (m.group(1) ?? m.group(2))!;
    if (kVariablesPlantilla.contains(v)) {
      final dato = datos[v];
      if (dato == null) {
        // A10-21·b: permitida pero SIN dato: queda literal
        // y se reporta para bloquear el envío.
        if (!sinDato.contains(v)) sinDato.add(v);
        return m.group(0)!;
      }
      return dato;
    }
    if (!bloqueadas.contains(v)) bloqueadas.add(v);
    return m.group(0)!;
  }

  // 1.36 H-C2 (136-976): UNA sola pasada con la regex
  // alterna (doble primero, simple después). Con dos
  // pasadas, un VALOR insertado que trajera llaves se
  // re-escaneaba y podía sustituirse o corromperse en
  // la segunda; en una pasada lo insertado no se toca.
  final texto = cuerpo.replaceAllMapped(_reVariablePlantilla, sustituir);
  return PlantillaRender(texto, bloqueadas, sinDato);
}

/// Aviso de frescura (puro: [ahora] se inyecta para testear).
/// Null = sync fresca y sin cola: se puede enviar sin aviso.
/// [ultimoPullIso]: meta ultimo_pull_ts (ISO con offset o null).
String? avisoFrescura({
  String? ultimoPullIso,
  required int opsPendientes,
  required DateTime ahora,
}) {
  if (opsPendientes > 0) {
    return '⚠️ Tienes $opsPendientes '
        '${opsPendientes == 1 ? 'operación pendiente' : 'operaciones pendientes'} '
        'de subir. '
        'Confirma si el cliente ya pagó en el turno antes de enviar';
  }
  if (ultimoPullIso == null || ultimoPullIso.isEmpty) {
    return '⚠️ Sin registro de sincronización. '
        'Confirma si el cliente ya pagó en el turno antes de enviar';
  }
  final ts = DateTime.tryParse(ultimoPullIso);
  // (1.36 H-B4 136-974) un sello presente pero no
  // parseable NO es «todo fresco»: es «sin registro
  // válido», el mismo aviso que la ausencia de sello.
  if (ts == null) {
    return '⚠️ Sin registro válido de sincronización. '
        'Confirma si el cliente ya pagó en el turno antes de enviar';
  }
  // Yunque B (YB-CLI-06): `ahora` llega como ahoraHabana()
  // (hora de pared) y el sello parseado es un instante UTC:
  // se normaliza con aHabana antes de restar, como en hace(),
  // para que el aviso de «sync vieja» no salte ni se duerma
  // por la zona del teléfono.
  // 1.36 H-C2 (136-975): TODO sello parseado se normaliza
  // con aHabana(ts.toUtc()) — un sello sin offset se
  // parseaba como hora local del dispositivo y, fuera de
  // La Habana, la resta salía desplazada.
  // F1F-20: el umbral son las 2 h EXACTAS sobre la
  // duración, no las horas enteras truncadas (entre
  // 2 h 00 y 2 h 59 el aviso no salía).
  final dif = ahora.difference(aHabana(ts.toUtc()));
  if (dif >= const Duration(hours: 2)) {
    return '⚠️ Última sync hace ${dif.inHours} h. '
        'Confirma si el cliente ya pagó en el turno antes de enviar';
  }
  return null;
}

/// --- P-GES-63: envío veraz de plantillas -------------------------

/// Titular de decisión nº 5 (DECIDIDO 2026-12-09): las
/// plantillas las envían el dueño Y los entrenadores; la
/// cuenta de solo lectura solo mira. Sin sesión resuelta
/// no se envía (fail-closed).
bool puedeEnviarPlantillas({
  required bool haySesion,
  required bool esSoloLectura,
}) =>
    haySesion && !esSoloLectura;

/// El texto FINAL de un envío: el renderizado más la línea
/// de cierre de la casa si aún no la lleva. Lo usan IGUAL
/// la vista previa y el envío — antes la previa componía
/// un texto y el envío salía con otro (la previa no
/// enseñaba la línea que sí salía al cliente).
String textoFinalEnvioPlantilla(String textoRender, String lineaCierre) {
  if (textoRender.contains('58191577')) return textoRender;
  return '$textoRender$lineaCierre';
}

/// Bloqueos del envío por ESTA vía (la de plantillas a un
/// cliente): lo que la plantilla pide y este envío no
/// puede dar BLOQUEA, no sale disfrazado de «—».
/// - Variables no permitidas en el cuerpo (quedan
///   literales en el render: el cliente las leería tal
///   cual, con llaves).
/// - {{folio_recibo}}: es variable blanca, pero su dato
///   solo existe en el cobro que genera el recibo; esta
///   vía no lo tiene y no lo inventa.
List<String> bloqueosEnvioPlantilla({
  required PlantillaRender render,
  required String cuerpo,
}) {
  final bloqueos = <String>[];
  if (render.bloqueadas.isNotEmpty) {
    bloqueos.add('La plantilla usa variables no permitidas '
        '(${render.bloqueadas.map((b) => '{{$b}}').join(', ')}): '
        'saldrían tal cual, con las llaves, en el mensaje.');
  }
  // A10-21·b: permitidas sin dato (salvo folio_recibo, que
  // tiene su propio bloqueo justo debajo).
  final sinDato = render.sinDato.where((v) => v != 'folio_recibo');
  if (sinDato.isNotEmpty) {
    bloqueos.add('La plantilla usa variables sin dato en '
        'este envío '
        '(${sinDato.map((b) => '{{$b}}').join(', ')}): '
        'saldrían tal cual, con las llaves, en el mensaje.');
  }
  final usaFolio = _reFolioRecibo.hasMatch(cuerpo);
  if (usaFolio) {
    bloqueos.add('La plantilla usa {{folio_recibo}}: ese dato '
        'solo existe en el recibo de un cobro y no viaja en '
        'este envío. Quita la variable o envía el recibo '
        'desde el cobro.');
  }
  return bloqueos;
}

/// --- Persistencia (tabla local plantilla_mensaje) ---------------

Future<List<Map<String, dynamic>>> listarPlantillas() async {
  final db = await LocalDb.instance.db;
  final rows = await db.query('plantilla_mensaje',
      where: 'activa=1', orderBy: 'nombre ASC');
  return rows.map(Map<String, dynamic>.from).toList();
}

Future<String> crearPlantilla(String nombre, String cuerpo) async {
  final db = await LocalDb.instance.db;
  final id = const Uuid().v4();
  final ts = isoHabana(ahoraHabana());
  await db.transaction((txn) async {
    await txn.insert('plantilla_mensaje', {
      'id': id,
      'nombre': nombre,
      'cuerpo': cuerpo,
      'activa': 1,
      'creada_ts': ts,
      'actualizada_ts': ts,
    });
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'upsert_plantilla_mensaje',
      payload: {'id': id, 'nombre': nombre, 'cuerpo': cuerpo},
      txn: txn,
    );
  });
  return id;
}

Future<void> editarPlantilla(
    String id, String nombre, String cuerpo) async {
  final db = await LocalDb.instance.db;
  final ts = isoHabana(ahoraHabana());
  await db.transaction((txn) async {
    await txn.update(
        'plantilla_mensaje',
        {'nombre': nombre, 'cuerpo': cuerpo, 'actualizada_ts': ts},
        where: 'id=?',
        whereArgs: [id]);
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'upsert_plantilla_mensaje',
      payload: {'id': id, 'nombre': nombre, 'cuerpo': cuerpo},
      txn: txn,
    );
  });
}

/// Eliminar = inactivar + op (nunca DELETE físico en la tabla).
Future<void> eliminarPlantilla(String id) async {
  final db = await LocalDb.instance.db;
  final ts = isoHabana(ahoraHabana());
  await db.transaction((txn) async {
    await txn.update(
        'plantilla_mensaje',
        {'activa': 0, 'actualizada_ts': ts},
        where: 'id=?',
        whereArgs: [id]);
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: 'delete_plantilla_mensaje',
      payload: {'id': id},
      txn: txn,
    );
  });
}
