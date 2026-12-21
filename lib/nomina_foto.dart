/// 1.23 (B3 Paso 3b, diseño de Argón): la FOTO de componentes
/// de la nómina del mes, compartida entre la pantalla de
/// Nómina y la tarjeta de nómina del Panel del dueño.
///
/// Argón pidió «extraer el neto a NominaCalc y consumirlo en
/// ambos». El ensamblado no vive en nomina_calc.dart porque
/// nomina_bonos.dart ya importa nomina_calc.dart (el ciclo
/// impediría que NominaCalc usara BonosNominaService); vive
/// aquí, a nivel de datos, sin UI: tarifa, comisiones por
/// dosis del espejo de ventas, libro corrido de adelantos con
/// sus fotos de liquidación, y el estado liquidada/
/// confirmación por entrenador.
///
/// También vive aquí [leerBonosMesConMigracion] (la migración
/// legada de bonos desde SharedPreferences + la lectura del
/// mes): pantalla y panel deben leer los bonos por el MISMO
/// camino o sus cifras divergen (delta del panel B3 Paso 3).
/// Lo que NO incluye: el conteo de clientes del mes
/// (NominaPrecalc / NominaCalc, que cada pantalla lee por su
/// cuenta pero de la misma definición única).
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'adelantos.dart';
import 'app_log.dart';
import 'auth.dart';
import 'localdb.dart';
import 'nomina_bonos.dart';
import 'nomina_calc.dart';
import 'entrenador_identidad.dart';
import 'nomina_precalc.dart';
import 'perfil.dart';
import 'tiempo.dart';

/// La foto del mes: todo lo que la pantalla de Nómina y la
/// tarjeta del panel necesitan para armar el neto por
/// entrenador con [NominaCalc.totalVivo].
typedef FotoNominaMes = ({
  int tarifa,
  // 1.50 A9b-14: false si el CÁLCULO de comisiones cayó
  // en su red de seguridad — la foto sirve para preparar
  // la base pero NO es válida para pagar hasta recalcular.
  bool comisionesCalculadas,
  Map<String, ({int dosis, double total})> comisionDosis,
  Map<String, ({String id, int? telegramId, String nombre})> personas,
  Map<String, List<Map<String, dynamic>>> eventosPorEnt,
  Map<String, MesLibroAdelantos> libroMes,
  // 20×20 T5 · M08-03: el estado REAL de respaldo, no un
  // bool que funde «confirmada» con «solo en cola en este
  // teléfono» (esa distinción es la que rotula la UI).
  Map<String, EstadoLiquidacionNomina> liquidadas,
  Map<String, Map<String, dynamic>?> confirmaciones,
});

/// 1.49 (A9b-10): la lista fija de entrenadores de nómina,
/// ÚNICA definición: la iteran [netoTotalDueno] aquí y
/// `totalNetoNomina` en nomina_total.dart (antes cada una
/// llevaba su literal ['duany','gabriel'] con los mismos
/// defaults; la única diferencia entre ambas sigue siendo
/// que el neto del dueño excluye liquidados).
const entrenadoresNominaFijos = ['duany', 'gabriel'];

/// Saldo PENDIENTE de pago a los entrenadores en el mes de la
/// foto, para la línea «a pagar» del dueño: suma de
/// [NominaCalc.totalVivo] de duany y gabriel (la misma lista
/// fija de la pantalla) con la base compartida
/// clientes×tarifa, EXCLUYENDO a quien ya tiene la nómina del
/// mes liquidada (ya cobró: no es «a pagar»). Si ambos están
/// liquidados, el pendiente es 0.
///
/// null si la foto está INCOMPLETA para algún entrenador de
/// la lista fija (no está en usuarios_apk, su id viene vacío
/// o su vuelta del ensamblado no terminó — sin entrada en
/// `liquidadas`): una cifra parcial disfrazada de completa
/// sobreestima el importe; el panel pinta «-- CUP», nunca un
/// número inventado (regla de Argón + delta del panel B3-3).
double? netoTotalDueno(
  FotoNominaMes foto, {
  required int clientesPagados,
  required List<Map<String, dynamic>> bonos,
}) {
  // 1.50 A9b-14: sin comisiones calculadas no hay neto
  // válido para pagar: el panel pinta «--», no un número
  // al que le faltan las comisiones.
  if (!foto.comisionesCalculadas) return null;
  for (final ent in entrenadoresNominaFijos) {
    final persona = foto.personas[ent];
    if (persona == null ||
        persona.id.isEmpty ||
        !foto.liquidadas.containsKey(ent)) {
      return null;
    }
  }
  final base = clientesPagados * foto.tarifa.toDouble();
  var total = 0.0;
  for (final ent in entrenadoresNominaFijos) {
    // M08-03: confirmada y pendienteSync excluyen del «a
    // pagar» (en ambos casos ya consta marcada como pagada);
    // lo que cambia entre ellas es el rótulo, no el neto.
    if (foto.liquidadas[ent] != EstadoLiquidacionNomina.noLiquidada) {
      continue;
    }
    final comision = foto.comisionDosis[ent] ?? (dosis: 0, total: 0.0);
    final libro = foto.libroMes[ent];
    total += NominaCalc.totalVivo(
      base: base,
      bono: NominaCalc.bonosPara(bonos, ent),
      comision: comision.total,
      adelantos: libro?.adelantos ?? 0,
      deudaEntrante: libro?.deudaEntrante ?? 0,
    );
  }
  return total;
}

/// Los bonos del mes [pref] con la migración legada aplicada:
/// si en SharedPreferences queda la lista vieja del mes en
/// curso (o el bono simple anterior), se migra UNA vez a
/// gym.db (ops + sello en [BonosNominaService.migrarDesdePrefs])
/// y se borran las claves; después se lee la lista vigente.
///
/// Vive aquí, compartida entre la pantalla de Nómina y el
/// Panel del dueño (delta del panel B3 Paso 3): el panel leía
/// los bonos SIN migrar y su neto podía omitir un bono legado
/// que la pantalla sí incorporaba al abrirla — dos cifras
/// distintas para el mismo mes. Cuerpo movido verbatim desde
/// _NominaScreenState._cargar.
Future<List<Map<String, dynamic>>> leerBonosMesConMigracion(
    String pref) async {
  final prefs = await SharedPreferences.getInstance();
  final ahora = ahoraHabana();
  // (1.36 H-A2 136-806) la migración legada SOLO corre para el
  // mes EN CURSO: las claves de prefs son del mes actual por
  // construcción, y migrarlas con el pref de un mes histórico
  // (una consulta del panel sobre septiembre, p. ej.) sellaba
  // los bonos de ESTE mes dentro de aquel — históricos
  // contaminados con bonos que no les pertenecen.
  final prefActual =
      '${ahora.year}-${ahora.month.toString().padLeft(2, '0')}';
  if (pref != prefActual) {
    return BonosNominaService.instance.leerBonos(pref);
  }
  final claveLista = 'nomina_bonos_${ahora.year}_${ahora.month}';
  final claveSimple = 'nomina_bono_${ahora.year}_${ahora.month}';
  List<Map<String, dynamic>> bonos = [];
  final jsonStr = prefs.getString(claveLista);
  if (jsonStr != null && jsonStr.isNotEmpty) {
    // 1.50 A9b-17: salvamento FILA A FILA del JSON legado —
    // antes una sola entrada sucia tumbaba la lista entera
    // (el cast en bloque caía al catch y los bonos legibles
    // se perdían con ella). Lo irrecuperable se descarta
    // con registro; lo legible migra.
    try {
      final lista = jsonDecode(jsonStr);
      if (lista is List) {
        var descartadas = 0;
        for (final e in lista) {
          try {
            bonos.add(Map<String, dynamic>.from(e as Map));
          } catch (_) {
            descartadas++;
          }
        }
        if (descartadas > 0) {
          AppLog.error('nomina', 'bonos_legado_filas_descartadas',
              d: '$descartadas de ${lista.length}');
        }
      }
    } catch (e) {
      AppLog.error('nomina', 'bonos_legado_json_ilegible', d: '$e');
    }
  } else {
    // Migración: bono simple viejo → entrada en la lista.
    final bonoViejo = prefs.getDouble(claveSimple);
    if (bonoViejo != null && bonoViejo != 0) {
      bonos.add({
        'id': DateTime.now().millisecondsSinceEpoch.toString(),
        'entrenador': 'ambos',
        'monto': bonoViejo,
        'nota': 'Migrado del sistema anterior',
        'creado_en': ahoraHabana().toIso8601String(),
      });
    }
  }
  if (bonos.isNotEmpty) {
    // 1.14 (Fix 4): si el sello ya existe, la migración YA
    // entró (cierre entre el commit y el borrado de prefs):
    // no se re-encola, solo se borran las prefs. Si no hay
    // sello, migrarDesdePrefs encola + sella en una sola
    // transacción y luego se borran las prefs.
    final sello = BonosNominaService.claveSelloMigracionPrefs(pref);
    if (await LocalDb.instance.getMeta(sello) != '1') {
      await BonosNominaService.instance.migrarDesdePrefs(bonos, pref);
    }
    await prefs.remove(claveLista);
    await prefs.remove(claveSimple);
  }
  return BonosNominaService.instance.leerBonos(pref);
}

/// Contador de lecturas de huella (1.49, A9b-12): los
/// componentes que NO se pudieron leer llevan el número
/// de ESTA lectura en su marca — dos lecturas con el
/// mismo componente ilegible ya no producen la misma
/// huella, así que un fallo persistente no puede fingir
/// estabilidad (antes los tokens constantes 'precalc:?',
/// 'tabla:sin', 'ops:?' coincidían en ambas lecturas y
/// la foto rasgada pasaba la guardia).
int _lecturasHuellaFoto = 0;

/// 1.49 (A9b-01): FNV-1a de 64 bits para resumir el payload
/// de cada op en la huella de la foto: la huella solo se
/// COMPARA dentro del propio ensamblado (antes/después), así
/// que basta un resumen por op en vez de concatenar los
/// payloads enteros en una cadena gigante por lectura.
String _fnvTextoFoto(String s) {
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(s)) {
    h ^= b;
    h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return h.toRadixString(16);
}

/// Huella barata de los insumos de la foto (1.28, M3-A4):
/// la huella del precálculo (pagos + clientes) + conteo y
/// suma de sync_seq de los espejos que la foto lee (ventas de
/// servicios, adelantos, bonos) + el tamaño de la cola de
/// lectura + la meta de usuarios. Si un insumo se mueve
/// DURANTE el ensamblado, la huella cambia.
/// 1.50 (A9b-13): la huella de insumos, pública para que los
/// ensambladores que componen SOBRE la foto (totalNetoNominaMes)
/// puedan verificar que nada cambió entre sus lecturas.
Future<String> huellaInsumosFoto() => _huellaInsumosFoto();

Future<String> _huellaInsumosFoto() async {
  final selloLectura = ++_lecturasHuellaFoto;
  final partes = <String>[];
  try {
    partes.add(await NominaPrecalc.instance.huella());
  } catch (_) {
    partes.add('precalc:ilegible#$selloLectura');
  }
  final db = LocalDb.instance;
  for (final tabla
      in const ['servicio_ventas', 'adelantos', 'nomina_bonos']) {
    try {
      final d = await db.db;
      final r = await d.rawQuery('SELECT COUNT(*) AS c, '
          'COALESCE(SUM(sync_seq), 0) AS s FROM $tabla');
      partes.add('$tabla:${r.first['c']}/${r.first['s']}');
    } catch (_) {
      partes.add('$tabla:ilegible#$selloLectura');
    }
  }
  try {
    final ops = await db.pendingOpsLectura();
    // 1.49 (A9b-01): por op entra su FNV, no el payload entero.
    partes.add('ops:${ops.length}:${ops.map((o) => '${o['op_uuid']}:${o['estado']}:${_fnvTextoFoto('${o['payload'] ?? ''}')}').join(',')}');
  } catch (_) {
    partes.add('ops:ilegible#$selloLectura');
  }
  try {
    final u = await db.getMeta('usuarios_apk');
    partes.add('usuarios:${u ?? ''}');
  } catch (_) {
    partes.add('usuarios:ilegible#$selloLectura');
  }
  return partes.join('|');
}

/// Arma la foto del mes [pref] ('YYYY-MM'). Cuerpo movido
/// verbatim desde _NominaScreenState._cargar (1.23): la
/// pantalla lo consume para su estado y el panel para su
/// tarjeta; no pueden divergir.
///
/// 1.28 (M3-A4): la foto se arma con GUARDIA DE HUELLA, como
/// ya hacía el precálculo: se toma la huella de los insumos
/// antes y después de ensamblar y, si cambió en medio (un
/// sync bajó ventas o llegó un adelanto mientras se leía), se
/// re-ensambla UNA vez y se devuelve la foto nueva. Antes las
/// lecturas sucesivas del ensamblado podían componer una foto
/// que nunca existió (comisiones de antes del sync con libro
/// de después).
Future<FotoNominaMes> fotoNominaMes(String pref) async {
  // 1.49 (A9b-12 · CRÍTICA): la foto SOLO se sirve si la
  // huella posterior confirma que los insumos no se
  // movieron DURANTE su ensamblado — también tras el
  // tercer intento (antes el tercer ensamblado se
  // devolvía sin verificar: si también nació rasgado, se
  // servía como válido). Si los insumos no se quedan
  // quietos en 3 ensamblados, se SEÑALA el fallo y cada
  // llamador enseña el suyo (la pantalla, su EstadoError
  // con reintento; el Panel y los totales conservan el
  // valor anterior) — nunca una foto que no existió.
  var antes = await _huellaInsumosFoto();
  for (var intento = 1; intento <= 3; intento++) {
    final foto = await _armarFotoNominaMes(pref);
    final despues = await _huellaInsumosFoto();
    if (antes == despues) return foto;
    antes = despues;
  }
  throw StateError('Los datos de la nómina no dejaron de '
      'cambiar mientras se armaba la foto del mes: no se '
      'sirve una foto a medias.');
}

/// 1.49 (A9b-05): caché del espejo de ventas de servicios
/// entre ENSAMBLADOS de la foto: la guardia de huella puede
/// re-ensamblar hasta 3 veces y cada ensamblado cargaba el
/// espejo entero. El sello es el mismo agregado barato de
/// la huella (conteo + suma de sync_seq): si las ventas se
/// movieron, el sello cambia y se relee; si no, la lista
/// cacheada es la misma que releería allMirror.
List<Map<String, dynamic>>? _ventasServCacheFoto;
String? _ventasServSelloFoto;

Future<List<Map<String, dynamic>>> _ventasServicioFoto() async {
  final db = LocalDb.instance;
  String? sello;
  try {
    final d = await db.db;
    final r = await d.rawQuery('SELECT COUNT(*) AS c, '
        'COALESCE(SUM(sync_seq), 0) AS s FROM servicio_ventas');
    sello = '${r.first['c']}/${r.first['s']}';
  } catch (_) {
    sello = null; // sin sello no hay caché: se lee directo
  }
  final cache = _ventasServCacheFoto;
  if (sello != null && cache != null && _ventasServSelloFoto == sello) {
    return cache;
  }
  final ventas = await db.allMirror('servicio_ventas');
  if (sello != null) {
    _ventasServCacheFoto = ventas;
    _ventasServSelloFoto = sello;
  }
  return ventas;
}

Future<FotoNominaMes> _armarFotoNominaMes(String pref) async {
  // 1.23 (Delta Argón 4ª#4): precargas ÚNICAS de la foto —
  // usuarios_apk se leía y parseaba DOS veces (comisiones y
  // adelantos) y los ids de Cuentas a la Casa se re-escaneaban
  // en cada conteo mensual de la cadena de adelantos.
  // 1.49 (A9b-07): la decodificación de usuarios_apk es
  // la compartida de entrenador_identidad, en su modo
  // ESTRICTO (la foto señala el fallo, M5-02: no degrada).
  final List<Map<String, dynamic>> usuariosApk;
  try {
    usuariosApk = await usuariosApkEstricto();
  } catch (_) {
    // 1.39 (Argón M5-02, BLOQUEANTE): un FALLO de lectura o de
    // parseo ya no se degrada a «sin usuarios» en silencio —
    // la foto salía con las personas vacías y los netos en
    // cero sin ninguna señal. Se SEÑALA con un error y cada
    // llamador enseña el suyo (la pantalla de Nómina, su
    // EstadoError con reintento). La AUSENCIA del meta (aún
    // no descargado) no es un fallo: la lista vacía sigue
    // siendo la respuesta honesta a «todavía no hay datos».
    throw StateError(
        'No se pudo leer la lista de usuarios de la app.');
  }
  Set<int>? cuentasCasaPre;
  try {
    cuentasCasaPre = await LocalDb.instance.idsCuentasCasa();
  } catch (_) {
    cuentasCasaPre = null; // cada conteo leerá por su cuenta
  }
  // 1.49 (A9b-04): la cola de anulaciones también se
  // precarga UNA vez para toda la cadena de meses.
  Set<int>? anuladosColaPre;
  try {
    anuladosColaPre =
        await LocalDb.instance.pagosAnuladosEnCola();
  } catch (_) {
    anuladosColaPre = null; // cada conteo leerá por su cuenta
  }
  final tarifa =
      await PerfilService.instance.getPagoEntrenador();
  // F1F-16: tarifa 0 = «sin confirmar» (ni ajustes
  // sincronizados ni edición local): la foto se BLOQUEA
  // con error visible en vez de liquidar con el 150
  // sembrado que devolvía la lectura antes de 1.48.
  if (tarifa <= 0) {
    throw StateError(
        'Tarifa de nómina sin confirmar: sincroniza los '
        'ajustes antes de calcular la nómina.');
  }
  // v1.8.0: comisión por dosis del mes (espejo de ventas de
  // servicios; función pura de NominaCalc). La clave sale del
  // nombre registrado del vendedor.
  final comisionDosis = <String, ({int dosis, double total})>{};
  // 1.50 A9b-14: marca de validez de las comisiones.
  var comisionesCalculadas = true;
  // Autoauditoría 1.22 #1: clave → TODOS sus telegram_id
  // (para las comisiones POR MES del libro, ver
  // comisionesPorMesDesdeVentasMulti).
  var tidsPorClave = <String, List<int>>{};
  var ventasServ = <Map<String, dynamic>>[];
  try {
    ventasServ = await _ventasServicioFoto();
  } catch (_) {
    // 1.39 (Argón M5-02, BLOQUEANTE): el espejo de ventas
    // ilegible ya no se degrada a «sin comisiones» en
    // silencio (la nómina salía con la comisión a cero sin
    // ninguna señal): se SEÑALA con un error, como el fallo
    // de usuarios_apk de arriba.
    throw StateError(
        'No se pudo leer el espejo de ventas de servicios.');
  }
  try {
    final miTid = AuthService().telegramId;
    // Fix 1.15 (caso 2026-10-27): iterar también a quienes
    // GANARON comisión, no solo a quienes registraron. El
    // nombre del que solo ganó sale de usuarios_apk (precarga
    // única de arriba, 4ª#4).
    final nombrePorTid = NominaCalc.tidsConComisionServicio(
        ventasServ, usuariosApk);
    tidsPorClave = {};
    // F1D-21: atribuir por telegramId contra la foto de personas
    // (usuariosApk): el tid de cada persona sale de SU fila, no
    // del substring de su nombre en las ventas. El nombre solo
    // queda como etiqueta de la clave de persona.
    for (final u in usuariosApk) {
      final tidU = LocalDb.normalizarTelegramId(u['telegram_id']);
      if (tidU == null || !nombrePorTid.containsKey(tidU)) continue;
      final clave = NominaCalc.claveEntrenador('${u['username'] ?? ''}') ??
          NominaCalc.claveEntrenador('${u['nombre'] ?? ''}');
      if (clave != null) {
        tidsPorClave.putIfAbsent(clave, () => []).add(tidU);
      }
    }
    // Respaldo: tids con comision sin fila en usuariosApk se
    // agrupan por su nombre (etiqueta), como antes.
    for (final e in nombrePorTid.entries) {
      final ya = tidsPorClave.values.any((l) => l.contains(e.key));
      if (ya) continue;
      final clave = NominaCalc.claveEntrenador(e.value);
      if (clave != null) {
        tidsPorClave.putIfAbsent(clave, () => []).add(e.key);
      }
    }
    for (final tid in nombrePorTid.keys) {
      final r = NominaCalc.comisionDosisDesdeVentas(
          ventasServ, tid, pref);
      if (r.total == 0 && r.dosis == 0) continue;
      // #6 (Argón nómina): llave única (igual que el libro).
      // N-3 (1.22): ACUMULAR, no sobrescribir (dos tid
      // históricos pueden caer en la misma clave).
      // 1.50 (A9b-16): la cubeta sale de tidsPorClave (la
      // atribución por telegram_id de F1D-21), no de la
      // etiqueta de ventas; la etiqueta queda de respaldo.
      String? clave;
      for (final e in tidsPorClave.entries) {
        if (e.value.contains(tid)) {
          clave = e.key;
          break;
        }
      }
      clave ??= NominaCalc.claveEntrenador(nombrePorTid[tid]);
      if (clave != null) {
        final prev = comisionDosis[clave];
        comisionDosis[clave] = prev == null
            ? r
            : (
                dosis: prev.dosis + r.dosis,
                total: prev.total + r.total
              );
      }
      if (tid == miTid) comisionDosis['mi'] = r;
    }
  } catch (e) {
    // El CÁLCULO sobre la lista ya leída no rompe la foto
    // (la lectura en sí se señala arriba, M5-02): la base
    // se prepara igual, pero 1.50 A9b-14: la foto queda
    // marcada «comisiones no calculadas» y NO vale para
    // pagar hasta recalcular — antes el fallo se tragaba
    // y la foto se fingía completa con comisiones a cero.
    comisionesCalculadas = false;
    AppLog.error('nomina', 'foto_comisiones_calculo_fallo',
        d: '$e');
  }
  // v1.8.0: adelantos — libro corrido hasta el mes en curso.
  // El bruto de cada mes sale de la MISMA definición de
  // «pagaron el mes» (NominaCalc) para que la cadena de deuda
  // sea auditable; las comisiones de cada mes salen del
  // espejo de ventas (fix Argón post-1.15: con solo la del
  // mes en curso, un mes anterior con adelantos por encima
  // de su base pero cubiertos por sus dosis generaba una
  // deuda entrante falsa). La lista de ventas se izó fuera
  // del try de comisiones para poder usarla aquí.
  final personasAdelantos =
      <String, ({String id, int? telegramId, String nombre})>{};
  try {
    // 4ª#4: se consume la precarga única de usuarios_apk.
    for (final m in usuariosApk) {
      // 1.39 (Argón M5-13c): una fila BLOQUEADA no entra en
      // el mapa de personas: un entrenador bloqueado seguía
      // contando para el neto del dueño (y un reemplazo con
      // el mismo nombre heredaba su cadena de deuda). Los
      // demás listados de personas ya filtran bloqueado.
      if (m['bloqueado'] == true || m['bloqueado'] == 1) {
        continue;
      }
      // #6 (Argón nómina): llave única (antes filtro
      // estricto aquí y contains en comisiones).
      // Argón Dinero #8: respaldo por NOMBRE si el
      // username no resuelve la clave (un username sin el
      // nombre dejaba a la persona fuera del mapa).
      final username =
          NominaCalc.claveEntrenador('${m['username'] ?? ''}') ??
              NominaCalc.claveEntrenador(
                  '${m['nombre'] ?? ''}');
      if (username != null) {
        // 20×20 T5 · M08-05: una persona SIN id real no
        // entra en la foto. Antes entraba en `personas`
        // pero el bucle de ensamblado la saltaba, así que
        // su tarjeta nacía en ceros y sin libro, eventos ni
        // estado: una fila rota pintada como dato. Sin
        // identidad no hay nómina que armar; el hueco queda
        // en bitácora y las superficies que exigen la foto
        // completa (neto del dueño) devuelven «no
        // comprobado», nunca un cero inventado.
        final idPersona = m['id']?.toString().trim() ?? '';
        if (idPersona.isEmpty || idPersona == 'null') {
          AppLog.error('nomina_foto', 'persona_sin_id',
              d: 'clave=$username nombre=${m['nombre'] ?? ''}');
          continue;
        }
        personasAdelantos[username] = (
          id: idPersona,
          // G#11 (Hy4): normalizarTelegramId tolera la
          // forma en TEXTO; el cast `(as num?)` lanzaba
          // antes del tryParse de respaldo y el try del
          // bucle descartaba a esta persona y a todas
          // las siguientes del mapa de adelantos.
          telegramId:
              LocalDb.normalizarTelegramId(m['telegram_id']),
          // 1.50 (A9b-15): conversión tolerante por fila: un
          // nombre no-String ya no aborta esta persona ni las
          // siguientes del mapa (el cast duro caía al catch
          // único del bucle).
          nombre: m['nombre']?.toString() ?? username,
        );
      }
    }
  } catch (_) {}
  final libroMes = <String, MesLibroAdelantos>{};
  final eventosPorEnt = <String, List<Map<String, dynamic>>>{};
  final liquidadas = <String, EstadoLiquidacionNomina>{};
  final confirmaciones = <String, Map<String, dynamic>?>{};
  // #6 (Argón nómina): conteo por mes memorizado (antes se
  // recalculaba por entrenador).
  final conteoCache = <String, int>{};
  for (final e in personasAdelantos.entries) {
    if (e.value.id.isEmpty) continue;
    final eventos = await AdelantosService.instance
        .eventosDe(e.value.id, telegramId: e.value.telegramId);
    eventosPorEnt[e.key] = eventos;
    var primero = pref;
    for (final ev in eventos) {
      final mm = '${ev['mes_nomina'] ?? ''}';
      // F-1 (1.50): solo un mes REAL siembra la cadena —
      // con «7 caracteres» entraban '2026-00'/'0001-01' y
      // el bucle de abajo colgaba la foto o lanzaba miles
      // de consultas.
      if (esMesIsoValido(mm) && mm.compareTo(primero) < 0) {
        primero = mm;
      }
    }
    final brutoPorMes = <String, double>{};
    var mes = primero;
    // F-1: avance garantizado y cota dura — si la cadena
    // no avanza o se pasa de la cota, la foto ABORTA
    // (como el conteo ilegible de F1D-07), no gira.
    var pasosCadena = 0;
    while (mes.compareTo(pref) <= 0) {
      // (M2-A A8) variante SEGURA del conteo: la otra devuelve
      // 0 ante un error de lectura y el ??= CONGELABA ese 0
      // como «nadie pagó» para toda la foto (base de nómina en
      // cero sin explicación). Ante error NO se cachea: este
      // pase usa el conteo plano y el siguiente recalcula.
      if (!conteoCache.containsKey(mes)) {
        final seguro = await NominaCalc.clientesQuePagaronElMesSeguro(
            mes,
            cuentasCasaPre: cuentasCasaPre,
            anuladosColaPre: anuladosColaPre);
        // F1D-07: conteo seguro null = fallo de lectura: abortar
        // la foto en vez de caer al conteo plano (base 0 fantasma).
        if (seguro == null) {
          throw StateError(
              'No se pudo leer el conteo de clientes del mes $mes.');
        }
        conteoCache[mes] = seguro;
      }
      final conteoMes = conteoCache[mes]!;
      brutoPorMes[mes] = conteoMes * tarifa.toDouble();
      // F-1: sin avance o sobre la cota, abortar.
      final siguiente = avanceMesCadena(mes);
      if (siguiente == null || ++pasosCadena > kMaxMesesCadenaNomina) {
        throw StateError(
            'La cadena de meses de adelantos no avanza en $mes.');
      }
      mes = siguiente;
    }
    // Autoauditoría 1.22 #1: las comisiones POR MES suman
    // TODOS los tid de la clave (el libro debe cuadrar con
    // el total N-3 y con la foto al liquidar); sin tid
    // conocidos se degrada como antes.
    final tidsClave = tidsPorClave[e.key] ?? const <int>[];
    final comisionesPorMes = tidsClave.isNotEmpty
        ? NominaCalc.comisionesPorMesDesdeVentasMulti(
            ventasServ, tidsClave, primero, pref)
        : (e.value.telegramId == null
            ? {pref: comisionDosis[e.key]?.total ?? 0}
            : NominaCalc.comisionesPorMesDesdeVentas(
                ventasServ, e.value.telegramId!, primero, pref));
    // #2 (Argón nómina): los bonos suman a la capacidad
    // del mes.
    final bonosPorMes = await BonosNominaService.instance
        .bonosPorMes(e.key, primero, pref);
    // N-5 (1.22): los meses ya liquidados mandan por su
    // foto, no por la tarifa viva (ver aplicarFotosLibro).
    await AdelantosService.instance.aplicarFotosLibro(
      brutoPorMes: brutoPorMes,
      comisionesPorMes: comisionesPorMes,
      bonosPorMes: bonosPorMes,
      conteoPorMes: conteoCache,
      entrenadorId: e.value.id,
      telegramId: e.value.telegramId,
    );
    final libro = libroAdelantos(
      eventos: eventos,
      brutoPorMes: brutoPorMes,
      comisionesPorMes: comisionesPorMes,
      bonosPorMes: bonosPorMes,
      hastaMes: pref,
    );
    for (final m in libro) {
      if (m.mes == pref) libroMes[e.key] = m;
    }
    // M08-03: la foto guarda el estado clasificado
    // (confirmada / solo en cola / no liquidada), no el
    // bool de nominaLiquidada que los fundía.
    liquidadas[e.key] = await AdelantosService.instance
        .estadoLiquidacionNomina(pref, e.value.id);
    confirmaciones[e.key] =
        await AdelantosService.instance.confirmacionNomina(
            pref,
            entrenadorId: e.value.id,
            telegramId: e.value.telegramId);
  }

  return (
    tarifa: tarifa,
    comisionesCalculadas: comisionesCalculadas,
    comisionDosis: comisionDosis,
    personas: personasAdelantos,
    eventosPorEnt: eventosPorEnt,
    libroMes: libroMes,
    liquidadas: liquidadas,
    confirmaciones: confirmaciones,
  );
}
