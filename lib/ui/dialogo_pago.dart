/// Diálogo unificado de pago (ficha del cliente y Agregar Pago).
///
/// Períodos: semana, quincena, meses y personalizado (días + monto
/// manuales). 1.15 (M5): este diálogo YA NO pide confirmación
/// propia: devuelve el payload al terminar el Paso 1 y la ÚNICA
/// confirmación antes de encolar es PreviewCobroScreen.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../auth.dart';
import '../app_log.dart';
import '../congelaciones_gestion.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../precio_cobro.dart';
import '../tarifa_especial.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import 'componentes.dart';
import 'foto_elegir.dart';
import 'diseno.dart';
import 'primitivas.dart';
import 'transferencia.dart';

/// Selección de período hecha en el diálogo.
class PeriodoSel {
  final String periodo; // semanal | quincenal | mensual | personalizado
  final int meses;
  final int dias; // solo personalizado
  final double monto; // calculado o manual
  // v1.0.16: id del tipo de pago dinámico elegido (si aplica)
  final String? tipoId;
  // v1.10.0 (Bloque 2, D6): escalón que decidió el monto (ver
  // precio_cobro.dart) y avisos no bloqueantes (especial vencida...).
  final String escalon;
  final List<String> avisos;
  // 1.39 (G-A-19): nombre REAL del tipo personalizado
  // elegido y el monto estándar vigente contra el que se
  // juzga un «50 %». Solo los trae la rama de tipo
  // personalizado: el sello del Preview/Recibo sale de
  // estos datos, no de un literal fijo.
  final String? nombreTipo;
  final double? montoEstandar;
  const PeriodoSel(
      {required this.periodo,
      this.meses = 1,
      this.dias = 0,
      required this.monto,
      this.tipoId,
      this.escalon = 'estandar',
      this.avisos = const [],
      this.nombreTipo,
      this.montoEstandar});
}

int _diasDe(PeriodoSel s) {
  switch (s.periodo) {
    case 'semanal':
      return 7;
    case 'quincenal':
      return 15;
    case 'personalizado':
      return s.dias;
    default:
      return 30 * s.meses;
  }
}

/// Fecha 'YYYY-MM-DD' de un [DateTime] wall-clock de La Habana
/// (campos tal cual, sin conversión: ya viene de [ahoraHabana()]).
String isoFechaHabana(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// 1.15 (C2, pura y probada): fecha calendario de un valor de cobro.
///
/// - 'YYYY-MM-DD' que sea una fecha REAL → tal cual.
/// - ISO con hora y offset/Z → se convierte a hora Habana PRIMERO
///   (vía [aHabana]) y luego se toma el día. NUNCA se toman los
///   primeros 10 caracteres de un timestamp UTC: pueden cambiar
///   el día en Habana (p. ej. 2026-10-26T02:30:00Z es 25-oct en
///   Habana).
/// - ISO con hora SIN offset → se toma su fecha tal cual (se
///   interpreta como wall-clock Habana, no como UTC).
/// - Fecha imposible ('2026-02-30') o texto no interpretable → null.
///
/// Un [DateTime] se lee por sus campos: en este diálogo los
/// DateTime ya son wall-clock Habana (ver [ahoraHabana]).
String? normalizarFechaCobro(dynamic v) {
  if (v is DateTime) return isoFechaHabana(v);
  if (v is! String || v.isEmpty) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v);
  if (m != null) {
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final dt = DateTime.utc(y, mo, d);
    if (dt.year != y || dt.month != mo || dt.day != d) return null;
    return v;
  }
  final conOffset = v.contains('Z') ||
      RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(v);
  if (conOffset) {
    // Panel Grupo B: DateTime.tryParse NORMALIZA fechas imposibles
    // ('2026-02-30' → 2026-03-02); validar la parte fecha con
    // round-trip ANTES de convertir, igual que la rama YYYY-MM-DD.
    final parte = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v);
    if (parte == null) return null;
    final y = int.parse(parte.group(1)!);
    final mo = int.parse(parte.group(2)!);
    final d = int.parse(parte.group(3)!);
    final chk = DateTime.utc(y, mo, d);
    if (chk.year != y || chk.month != mo || chk.day != d) return null;
  }
  final dt = DateTime.tryParse(v);
  if (dt == null) return null;
  if (conOffset) {
    final h = aHabana(dt);
    return isoFechaHabana(h);
  }
  final fecha = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v);
  if (fecha == null) return null;
  return normalizarFechaCobro(
      '${fecha.group(1)}-${fecha.group(2)}-${fecha.group(3)}');
}

/// 1.15 (C3, pura y probada): días vencidos entre un `pagado_hasta`
/// y una fecha de pago, ambas ya normalizadas a 'YYYY-MM-DD'.
/// null si alguna no es interpretable.
int? diasVencidosCobro(String? pagadoHasta, String fechaPagoIso) {
  final ph = normalizarFechaCobro(pagadoHasta);
  final fp = normalizarFechaCobro(fechaPagoIso);
  if (ph == null || fp == null) return null;
  // Panel Grupo B (DST): medianoches locales truncan un día al
  // cruzar un cambio de hora (un día DST dura 23 h en Habana).
  // Como ph/fp ya son 'YYYY-MM-DD' validados, la diferencia se
  // calcula sobre fechas de calendario en UTC. Solo alimenta el
  // texto «hace N días»; la DECISIÓN de vencido usa compareTo.
  DateTime aUtc(String iso) {
    final p = iso.split('-');
    return DateTime.utc(
        int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
  }

  return aUtc(fp).difference(aUtc(ph)).inDays;
}

/// 1.15 (C3, pura y probada): qué pasa con la decisión de
/// «siguió viniendo» cuando cambia la fecha del pago.
///
/// La decisión anterior SIEMPRE se invalida: [base] vuelve null.
/// - Si con la fecha nueva ya NO está vencida → no hay que
///   preguntar ([necesitaPregunta] false) y la base queda null.
/// - Si sigue vencida → hay que volver a preguntar antes de
///   aceptar ([necesitaPregunta] true); la base se fija con la
///   respuesta nueva, nunca con la anterior.
({bool necesitaPregunta, String? base}) recalcularBaseAlCambiarFecha({
  String? pagadoHasta,
  required String fechaPagoIso,
}) {
  final ph = normalizarFechaCobro(pagadoHasta);
  final fp = normalizarFechaCobro(fechaPagoIso);
  if (ph == null || fp == null || ph.compareTo(fp) >= 0) {
    return (necesitaPregunta: false, base: null);
  }
  return (necesitaPregunta: true, base: null);
}

/// 1.15 (C4, pura y probada): id de cliente tolerante para el
/// cobro: num (10.0 → 10) o String numérico ('10'); lo no
/// interpretable es 0 (flujo detenido, nunca encolado).
int idClienteCobro(Map<String, dynamic> cliente) {
  final v = cliente['id'];
  if (v is num) return v.toInt();
  if (v is String) {
    final i = int.tryParse(v.trim());
    if (i != null) return i;
    return double.tryParse(v.trim())?.toInt() ?? 0;
  }
  return 0;
}

/// 1.15 (m8, pura y probada): un pago personalizado es válido
/// solo con 1 <= días <= 3650 y monto positivo y finito.
bool validoPagoPersonalizado({required int dias, required double monto}) =>
    dias >= 1 && dias <= 3650 && monto > 0 && monto.isFinite;

String _etiquetaPeriodo(PeriodoSel s) {
  switch (s.periodo) {
    case 'semanal':
      return 'Semana';
    case 'quincenal':
      return 'Quincena';
    case 'personalizado':
      return '${s.dias} días (personalizado)';
    default:
      return '${s.meses} mes${s.meses == 1 ? '' : 'es'}';
  }
}

/// Métodos aceptados efectivos (panel 1.14, Luna + Kimi; pura y
/// probada): parsea el ajuste H1 (lista o texto por comas) y
/// devuelve (efectivo, transferencia). Sin dato o lista vacía →
/// ambos (no bloquear un cobro). Si el ajuste trae valores pero
/// NINGUNO es reconocido (p. ej. 'tarjeta', o 'transfer' en vez de
/// 'transferencia'), se ofrecen ambos: un ajuste mal escrito no
/// puede dejar el diálogo sin método visible (antes quedaba
/// 'transferencia' oculto como método por defecto).
({bool efectivo, bool transferencia}) metodosAceptadosEfectivos(
    Object? metodosRaw) {
  final metodosAceptados = metodosRaw is List
      ? metodosRaw.map((m) => '$m'.trim().toLowerCase()).toSet()
      : metodosRaw is String
          ? metodosRaw
              .split(',')
              .map((s) => s.trim().toLowerCase())
              .where((s) => s.isNotEmpty)
              .toSet()
          : <String>{};
  if (metodosAceptados.isEmpty) {
    return (efectivo: true, transferencia: true);
  }
  final efectivo = metodosAceptados.contains('efectivo');
  final transferencia = metodosAceptados.contains('transferencia');
  if (!efectivo && !transferencia) {
    return (efectivo: true, transferencia: true);
  }
  return (efectivo: efectivo, transferencia: transferencia);
}

/// Muestra el diálogo de pago para [cliente].
/// Devuelve el payload listo para encolar, o null si se canceló.
/// 1.37 (137-25): la rama «repetir el último cobro» (Panel
/// 18, 1.25) se retira entera — la superficie «Repetir
/// último cobro» salió de la ficha por orden de Jc
/// (2026-11-14) y ningún llamador la alcanzaba desde
/// entonces: quedaban la preselección, el atajo que saltaba
/// el Paso 1 y el bucle de reapertura de la ficha como
/// código muerto inalcanzable (ADJ-23, pieza 6).
/// Yunque 1.37 (E-01, ALTA): predicado FUSIONADO de
/// congelación a efectos del aviso previo al cobro — la pausa
/// NUEVA aprobada en curso (ids del espejo
/// `cliente_congelaciones`) O el estado legado 'congelado'
/// del propio cliente. Puro: la lectura del espejo la hace
/// [confirmarCobroEnCongelacion] y le pasa el conjunto.
bool clienteEnCongelacionParaCobro(Map<String, dynamic> cliente,
    {Set<int> idsPausaNueva = const {}}) {
  if ((cliente['estado'] as String?) == 'congelado') return true;
  // 20×20 T5 · S05-43: el id se lee con el lector
  // tolerante del cobro (idClienteCobro: 10.0 y '10.0'
  // también son 10) — el int.tryParse a pelo dejaba
  // pasar la pausa nueva justo en los ids decimales.
  final id = idClienteCobro(cliente);
  return id > 0 && idsPausaNueva.contains(id);
}

/// Yunque 1.37 (E-01, ALTA): EL aviso «Cliente en congelación»
/// (137-26), centralizado en el embudo de cobro. TODOS los
/// cobros de mensualidad pasan por [pagoDialogo] (ficha,
/// Listas, pantalla Cobrar del Dock, Directorio/Buscar por
/// botón, menú rápido y swipe, y Papelera), así que el aviso
/// vive aquí y no pantalla a pantalla: antes solo la ficha lo
/// enseñaba, y solo para la pausa nueva — Listas, el Dock y
/// el Directorio cobraban a un cliente con congelación en
/// curso recortándola en silencio. Devuelve true si se puede
/// cobrar (sin congelación, o el usuario aceptó cobrar de
/// todos modos); false si canceló en el aviso (no se cobra
/// nada). La lectura del espejo es tolerante: si falla, manda
/// el legado del mapa, como hacía la ficha.
Future<bool> confirmarCobroEnCongelacion(
    BuildContext context, Map<String, dynamic> cliente) async {
  var idsPausaNueva = const <int>{};
  var pausaVerificada = true;
  try {
    // F1E-23: triestado — si el espejo no se pudo leer, la
    // pausa queda SIN VERIFICAR y se dice antes de cobrar:
    // antes el fallo salía como «nadie congelado» y el
    // cobro recortaba la pausa en silencio.
    final r = await CongelacionesService.instance
        .idsCongeladosEnCurso(ahoraHabana());
    pausaVerificada = r.ok;
    idsPausaNueva = r.datos;
  } catch (_) {
    pausaVerificada = false;
  }
  // 1.50 (B9b-06): si el espejo falló Y el cliente consta
  // congelado por el legado, los dos hechos se preguntan
  // en UNA sola confirmación — antes el cobrador pasaba
  // dos «Cobrar de todos modos» seguidos por el mismo
  // cobro.
  final enCongelacion = clienteEnCongelacionParaCobro(cliente,
      idsPausaNueva: idsPausaNueva);
  // 20×20 T5 · S05-46: la consecuencia es UNA sola
  // redacción compartida por los tres avisos (antes
  // tres textos de 40-55 palabras casi duplicados que
  // podían divergir al tocar uno).
  const consecuenciaCongelacion =
      'Si le cobras, su vigencia se relanza desde este '
      'pago y los días de pausa restantes no se le '
      'devolverán.';
  if (!pausaVerificada && enCongelacion) {
    if (!context.mounted) return false;
    return DialogoApp.confirmar(context,
        titulo: 'Cliente en congelación, sin verificar',
        mensaje: 'No se pudo comprobar la congelación en '
            'el espejo local (fallo de lectura) y, por el '
            'registro guardado, este cliente consta en '
            'congelación. $consecuenciaCongelacion',
        aceptar: 'Cobrar de todos modos',
        cancelar: 'Cancelar');
  }
  if (!pausaVerificada) {
    if (!context.mounted) return false;
    final sigue = await DialogoApp.confirmar(context,
        titulo: 'Congelación sin verificar',
        mensaje: 'No se pudo comprobar si este cliente '
            'está en congelación aprobada (fallo de '
            'lectura local). Si le cobras y estaba en '
            'pausa: $consecuenciaCongelacion',
        aceptar: 'Cobrar de todos modos',
        cancelar: 'Cancelar');
    if (!sigue) return false;
  }
  if (!enCongelacion) {
    return true;
  }
  if (!context.mounted) return false;
  // 1.37 (137-26): cobro a mitad de congelación — el pago
  // relanza la vigencia desde su fecha y los días de
  // congelación desde ese pago ya no se devuelven: la
  // extensión que la pantalla de la congelación promete
  // entera se recorta. Se avisa ANTES de cobrar y se puede
  // cancelar sin cobrar nada. (Texto y semántica intactos:
  // son los de la ficha, que hasta la E-01 era su único
  // sitio.)
  final sigue = await DialogoApp.confirmar(context,
      titulo: 'Cliente en congelación',
      mensaje: 'Este cliente está en congelación. '
          '$consecuenciaCongelacion',
      aceptar: 'Cobrar de todos modos',
      cancelar: 'Cancelar');
  return sigue;
}

/// 20×20 T5 · S05-44: guarda de reentrada del PROPIO
/// embudo de cobro — la preparación (ajustes, tipos,
/// tarifas especiales) lleva varios awaits antes de abrir
/// el Paso 1 y un doble toque en cualquier llamador podía
/// lanzar dos preparaciones y dos diálogos. La guarda no
/// depende ya de cada llamador: vive aquí, se toma
/// síncrona y se suelta al cerrar el flujo.
bool _pagoDialogoEnCurso = false;

Future<Map<String, dynamic>?> pagoDialogo(
    BuildContext context, Map<String, dynamic> cliente) async {
  if (_pagoDialogoEnCurso) return null;
  _pagoDialogoEnCurso = true;
  try {
    return await _pagoDialogoReal(context, cliente);
  } finally {
    _pagoDialogoEnCurso = false;
  }
}

Future<Map<String, dynamic>?> _pagoDialogoReal(
    BuildContext context, Map<String, dynamic> cliente) async {
  // 20×20 T5 · S05-41: el consentimiento de congelación
  // se pide DESPUÉS de validar que el cobro es viable
  // (ajustes, tipos y precios ya cargados abajo) y justo
  // antes de abrir el Paso 1 — antes se pedía primero y
  // el cobro podía abortar después por una tarifa
  // ausente, con el consentimiento ya dado para nada.
  if (!context.mounted) return null;
  final aj = await LocalDb.instance.getAjustes();
  // Yunque B (YB-DIN-02): lector tolerante de la casa — el
  // blob de ajustes también se edita desde el bot/SQL y un
  // importe puede llegar como TEXTO: el cast duro `as num?`
  // lanzaba TypeError y bloqueaba el cobro.
  // P-GES-02 (1.48): SIN literal de reserva — si la clave
  // 'transferencia' falta o no es un importe válido, el cobro
  // por transferencia se bloquea y lo dice (abajo, al armar
  // preciosMapa), nunca cobra con los 2500 viejos inventados.
  final transfer = montoAjusteTolerante(aj['transferencia']);
  // 1.14 (D9): respetar los métodos aceptados en Ajustes (H1).
  // Antes el ajuste se guardaba pero nadie lo leía y el diálogo
  // ofrecía transferencia siempre. Sin dato (o lista vacía) se
  // ofrecen ambos para no bloquear un cobro.
  final metodos = metodosAceptadosEfectivos(aj['metodos_aceptados']);
  final aceptaEfectivo = metodos.efectivo;
  // 20×20 T5 · S05-42: si falta la tarifa de transferencia,
  // el método se retira de ESTE cobro (no se aborta todo).
  var aceptaTransfer = metodos.transferencia;
  // 1.37 (137-15, CAMPO-G1): los datos para transferir que
  // el Paso 1 enseña dentro del cobro por transferencia
  // (tarjeta de solo lectura para staff y dueño; editar
  // sigue en Administración). Salen de los mismos ajustes
  // ya cargados aquí.
  final datosTransferencia = <String, String>{
    'bandec': '${aj['tarjeta_bandec'] ?? ''}'.trim(),
    'bpa': '${aj['tarjeta_bpa'] ?? ''}'.trim(),
    'movil': '${aj['movil_confirmacion'] ?? ''}'.trim(),
    'titular': '${aj['titular'] ?? ''}'.trim(),
  };
  if (!context.mounted) return null;

  // v1.0.16: tipos dinámicos; menores ven precio reducido automáticamente
  final menor = esMenor(cliente['carnet'] as String?);
  final tipos = await getTiposPago(paraMenor: menor);
  if (!context.mounted) return null;
  if (tipos.isEmpty) {
    // 20×20 T3 · S05-45: un bloqueo del cobro no va en
    // un snack que caduca — diálogo persistente con la
    // recuperación nombrada.
    await DialogoApp.confirmar(
      context,
      titulo: 'No se puede cobrar',
      mensaje: 'No hay tipos de pago configurados. '
          'Configúralos en Administración → Tipos de pago '
          'y vuelve a abrir el cobro.',
      aceptar: 'Entendido',
      cancelar: '',
      icono: Icons.block_rounded,
    );
    return null;
  }

  // Tipo inicial: 'mensual' (o 'menores' si es menor)
  // v1.3.1 (Argón): filtrar tipos arriba del todo para que tipoSel,
  // DropdownButton y orElse trabajen sobre el mismo conjunto.
  // 20×20 T5 · S05-42: tiposDisp deja de ser final — si a
  // UN tipo le falta su precio, ese tipo sale de la oferta
  // (abajo), no se aborta el cobro entero.
  var tiposDisp = menor
      ? tipos.where((t) => t.id != 'mensual').toList()
      : tipos;
  // v1.10.0 (Bloque 2, D6): contexto de precio ÚNICO. Se carga una
  // vez (especiales del cliente + precios) y actual() usa la función
  // pura calcularPrecioCobro con la selección vigente. Los 3 puntos
  // de cobro ya bloquean Casa antes de llegar aquí; si aun así llega
  // una Casa, no se cobra (defensa, no camino normal).
  // 1.15 (M6): punto único de verdad, no comparación manual:
  // esCuentaCasa normaliza 1/true/'1' (y el resto es 0).
  final esCasa = esCuentaCasa(cliente);
  if (esCasa) {
    if (context.mounted) {
      mostrarSnack(context, 'Una Cuenta a la Casa no paga mensualidad.', significado: SignificadoChip.alerta);
    }
    return null;
  }
  // 1.15 (C4): id ya convertido y reutilizado en todo el flujo
  // (antes el payload hacía un cast directo a int? sin bloqueo).
  final clienteId = idClienteCobro(cliente);
  // 20×20 T3 · S05-50: la guarda del id va AQUÍ, antes
  // del Paso 1 — antes vivía tras el paso y abortaba en
  // silencio con el cobro ya tecleado: el flujo se
  // desvanecía sin decir por qué.
  if (clienteId <= 0) {
    if (context.mounted) {
      await DialogoApp.confirmar(
        context,
        titulo: 'No se puede cobrar',
        mensaje: 'Este cliente no tiene un identificador '
            'válido en este teléfono: no se puede cobrar '
            'sin saber a quién. Sincroniza y vuelve a '
            'intentarlo.',
        aceptar: 'Entendido',
        cancelar: '',
        icono: Icons.block_rounded,
      );
    }
    return null;
  }
  var filasEspecial = <Map<String, dynamic>>[];
  var especialSinVerificar = false;
  if (clienteId > 0) {
    try {
      // 1.50 A5a-23: SOLO desde el cobro, la fusión va en
      // modo estricto: si el espejo o el overlay no se
      // pudieron verificar, tarifasDeCliente LANZA y el
      // catch de abajo bloquea el cobro con aviso (antes
      // _todasFusionadas tragaba el fallo y la especial
      // invisible se cobraba como estándar en silencio).
      filasEspecial = await tarifasDeCliente(clienteId, estricto: true);
    } catch (e) {
      // Yunque B (YB-DIN-03): antes este catch era MUDO y el
      // diálogo seguía con la lista vacía: calcularPrecioCobro
      // caía a la tarifa estándar y se cobraba de más sin que
      // nadie lo viera (el caso Kevin: su especial de 1000 en
      // efectivo pasaba a 2000 estándar). Ahora el fallo queda
      // en la bitácora y el cobrador recibe un aviso no
      // bloqueante ANTES de abrir el diálogo.
      especialSinVerificar = true;
      AppLog.error('pago', 'tarifa_especial_fallo', d: '$e');
    }
  }
  if (especialSinVerificar && context.mounted) {
    // DIN2-5-04 (1.49, solo la cara de la cadena del
    // importe): el aviso NO bloqueante no bastaba — el snack
    // quedaba tapado por el diálogo modal y se cobraba la
    // tarifa plena a quien tiene especial pactada. Sin la
    // lectura de tarifas verificada NO se abre el cobro:
    // cobrar la estándar «por si acaso» es cobrar de más en
    // silencio. Se reintenta al reabrir el diálogo.
    // 20×20 T3 · S05-45: y el bloqueo se dice en diálogo
    // persistente, no en un snack largo que caduca.
    await DialogoApp.confirmar(
      context,
      titulo: 'No se puede cobrar todavía',
      mensaje: 'No se pudo comprobar la tarifa especial '
          'de este cliente: no se cobra hasta verificarla. '
          'Cierra y vuelve a abrir el cobro.',
      aceptar: 'Entendido',
      cancelar: '',
      icono: Icons.block_rounded,
    );
    return null;
  }
  // P-GES-02 (1.48): el mapa de precios se arma SOLO con lo
  // que de verdad existe (tipo del catálogo o clave de
  // ajustes); lo que falta NO entra con un literal viejo.
  double? montoTipo(String id) {
    for (final t in tipos) {
      if (t.id == id) return t.monto;
    }
    return null;
  }

  final preciosMapa = <String, double>{
    if (montoTipo('mensual') != null) 'mensual': montoTipo('mensual')!,
    if (montoTipo('menores') != null) 'menores': montoTipo('menores')!,
    if (transfer != null) 'transfer': transfer,
    if (montoTipo('semanal') != null) 'semanal': montoTipo('semanal')!,
    if (montoTipo('quincenal') != null)
      'quincenal': montoTipo('quincenal')!,
  };
  // P-GES-02: si falta la tarifa que un tipo OFRECIDO
  // necesita, ese tipo NO se ofrece — nunca se cobra con
  // un precio inventado. (El motor además exige cada
  // clave con PrecioNoDisponible como segunda barrera.)
  // 20×20 T5 · S05-42: antes la falta de UN precio (o el
  // de transferencia) abortaba TODO el cobro; ahora se
  // degrada con nombre: el tipo sin precio sale de la
  // oferta, la transferencia sin tarifa se retira como
  // método, y solo se aborta si no queda NADA cobrable
  // (o si falta la tarifa del propio cliente: la de
  // menores para un menor).
  {
    final clavePorTipo = <String, String>{
      'mensual': 'mensual',
      'menores': 'menores',
      'semanal': 'semanal',
      'quincenal': 'quincenal',
    };
    final retirados = <String>[];
    final conPrecio = <TipoPago>[];
    for (final t in tiposDisp) {
      final clave = clavePorTipo[t.id];
      if (clave == null || preciosMapa.containsKey(clave)) {
        conPrecio.add(t);
      } else {
        retirados.add(t.id);
      }
    }
    tiposDisp = conPrecio;
    if (aceptaTransfer &&
        tiposDisp.any((t) => t.id == 'mensual' || t.id == 'menores') &&
        !preciosMapa.containsKey('transfer')) {
      aceptaTransfer = false;
      retirados.add('transferencia');
    }
    final faltaPropia = menor && !preciosMapa.containsKey('menores');
    if (retirados.isNotEmpty) {
      AppLog.error('pago', 'tipos_sin_precio_retirados',
          d: retirados.join(','));
    }
    if (tiposDisp.isEmpty ||
        faltaPropia ||
        (!aceptaEfectivo && !aceptaTransfer)) {
      if (context.mounted) {
        await DialogoApp.confirmar(
          context,
          titulo: 'No se puede cobrar',
          mensaje: faltaPropia
              ? 'Falta la tarifa de menores en los ajustes: '
                  'no se puede cobrar a un menor sin su precio '
                  'vigente. Configúrala en Administración.'
              : 'Ningún tipo ofrecido tiene precio vigente: '
                  'no se puede cobrar sin un precio vigente. '
                  'Configúralos en Administración.',
          aceptar: 'Entendido',
          cancelar: '',
          icono: Icons.block_rounded,
        );
      }
      return null;
    }
    if (retirados.isNotEmpty && context.mounted) {
      mostrarSnack(context,
          'Sin precio vigente: no se ofrece '
          '${retirados.join(', ')} en este cobro.',
          significado: SignificadoChip.alerta);
    }
  }

  TipoPago? tipoPorId(String? id) {
    for (final t in tiposDisp) {
      if (t.id == id) return t;
    }
    return null;
  }

  // El tipo inicial: la tarifa del cliente (menores →
  // 'menores'; el resto → 'mensual').
  // F1F-29: adulto sin tipo mensual disponible = SIN
  // preselección (jamás el primero de la lista, que podía
  // ser la Oferta 50 %): el cobro se bloquea con el aviso
  // hasta que exista/se elija el tipo a mano.
  final tipoInicial = tipoInicialPago(tiposDisp, menor: menor);
  if (tipoInicial == null) {
    if (context.mounted) {
      mostrarSnack(context,
          'No hay un tipo de pago mensual disponible: '
          'configúralo en Administración antes de cobrar.',
          significado: SignificadoChip.error);
    }
    return null;
  }
  TipoPago tipoSel = tipoPorId(tipoInicial.id) ?? tipoInicial;
  // El valor inicial de abajo ya es el definitivo para menores
  // desde la 1.24 (Jc 2026-11-04): tipoInicialPago abre siempre
  // en 'menores'. (Antes regía el «MIN» del 2026-10-25: la
  // opción de 30 días más barata por defecto, derogado.)
  // (Los meses del paso viven en _DialogoPaso1Pago desde la 1.30.)
  String metodo = aceptaEfectivo ? 'efectivo' : 'transferencia';
  // F1 (1.20): foto del comprobante (solo transferencia). Es una
  // ruta LOCAL: viaja en el resultado con clave '_comprobante_ruta'
  // y la pantalla de confirmación la convierte en
  // 'comprobante_uuid' + fila en comprobantes_pago; la ruta en sí
  // NUNCA va en el payload de la op.
  // (La ruta la guarda el State de _DialogoPaso1Pago desde la 1.30.)
  // 1.15 (C1): fecha del pago en hora Habana, no DateTime.now()
  // crudo (la zona del dispositivo no es necesariamente Habana).
  DateTime fechaPago = ahoraHabana(); // v1.1: permite elegir fecha del pago
  // 1.30 (Oleada 7, clase B): los controladores de días y
  // monto del personalizado ya NO viven en esta función:
  // son del State de _DialogoPaso1Pago, que los dispone.
  // (Sustituye a la nota v1.3.1 de «los recoge el GC».)

  // 1.50 B3-07: la pregunta de cliente vencido («¿siguió
  // viniendo?») ya NO es un modal no descartable ANTES del
  // Paso 1: vive DENTRO del Paso 1 como elección en línea
  // (ver _DialogoPaso1Pago._preguntaVencido), con las
  // fechas de cada opción calculadas con el período
  // elegido en el momento. La base la devuelve el paso en
  // su resultado, como antes.
  String? basePago; // null = desde fechaPago (comportamiento actual)

  // 1.24 (Jc 2026-11-04): para menores, el tipo inicial es
  // SIEMPRE 'menores' (su tarifa). Deroga el «Default MIN» del
  // 2026-10-25 (la opción de 30 días más barata): la oferta
  // sigue en el desplegable para elegirla a mano, pero el
  // diálogo abre en la tarifa del menor. Ver tipoInicialPago.
  if (menor) {
    tipoSel = tipoInicialPago(tiposDisp, menor: true) ?? tipoSel;
  }


  // Paso 1: período y método. 1.30 (Oleada 7, clase B):
  // el paso vive en _DialogoPaso1Pago, StatefulWidget
  // dueño de diasCtrl/montoCtrl y del estado del paso;
  // devuelve la selección y las elecciones del paso.
  // (1.37, 137-25: el atajo «directo a la vista previa» de
  // repetir el cobro se retiró con el resto de la rama.)
  if (!context.mounted) return null;
  // Yunque 1.37 (E-01) + T5 · S05-41: aviso de
  // congelación en el único embudo, tras las
  // validaciones y antes de abrir el Paso 1. Si el
  // usuario cancela, no hay cobro.
  if (!await confirmarCobroEnCongelacion(context, cliente)) {
    return null;
  }
  if (!context.mounted) return null;
  final paso1 = await showDialog<_ResultadoPaso1Pago>(
      context: context,
      // 1.50 (B9b-09): el Paso 1 es un formulario de
      // captura — no se cierra tocando fuera (se perdían
      // los días/monto tecleados sin decir nada); se sale
      // por Cancelar, como el resto de capturas de la casa.
      barrierDismissible: false,
      builder: (ctx) => _DialogoPaso1Pago(
        cliente: cliente,
        menor: menor,
        esCasa: esCasa,
        tipos: tipos,
        tiposDisp: tiposDisp,
        filasEspecial: filasEspecial,
        preciosMapa: preciosMapa,
        aceptaEfectivo: aceptaEfectivo,
        aceptaTransfer: aceptaTransfer,
        datosTransferencia: datosTransferencia,
        tipoSelInicial: tipoSel,
        metodoInicialSel: metodo,
        fechaPagoInicial: fechaPago,
        basePagoInicial: basePago,
      ),
    );
  if (paso1 == null || !context.mounted) return null;

  // 1.15 (M5): ELIMINADO el diálogo interno «Confirmar pago»:
  // el payload se devuelve al terminar el Paso 1 y la ÚNICA
  // confirmación antes del encolado es PreviewCobroScreen
  // (cobrarConPreviewYRecibo), que muestra cliente, monto,
  // método, período y vencimiento. La vista previa obligatoria
  // NO se quita: queda como único paso.
  // 1.15 (C4): el id ya se validó ANTES del Paso 1
  // (S05-50): nunca se encola un cobro sin cliente.
  final s = paso1.sel;
  // 1.23 (Delta Argón 5ª#1): lectura DEFENSIVA del dueño para
  // la marca 'entregado' de abajo — el getter de sesión toca
  // Supabase.instance y lanza si la instancia no está
  // inicializada (tests sin Supabase). Mismo patrón defensivo
  // que queueOp con AuthService. En la app real Supabase
  // siempre está inicializado y esto no cambia nada.
  var esDuenoCobro = false;
  try {
    esDuenoCobro = AuthService().isOwner;
  } catch (_) {}
  final fpIso2 = isoFechaHabana(paso1.fechaPago);
  final nuevo = previewHastaDias(
      normalizarFechaCobro(cliente['pagado_hasta']), _diasDe(s),
      fechaPago: fpIso2, base: paso1.basePago);

  return {
    'cliente_id': clienteId,
    'periodo': s.periodo,
    // v1.3.1: tipo_id para que el servidor aplique el precio correcto
    // (ej. 2500 con transferencia en vez de 2000).
    if (s.tipoId != null) 'tipo_id': s.tipoId,
    // v1.3.1: meses solo tiene sentido en mensual.
    if (s.periodo == 'mensual') 'meses': s.meses,
    if (s.periodo == 'personalizado') 'dias': s.dias,
    // Monto calculado y vencimiento previsto: los usa la pantalla de
    // confirmación. El servidor los ignora (recalcula él mismo).
    'monto': s.monto,
    'pagado_hasta': nuevo,
    'metodo': paso1.metodo,
    // F1 (1.20): ruta LOCAL del comprobante (solo transferencia);
    // la confirmación la convierte en comprobante_uuid.
    if (paso1.comprobanteRuta != null &&
        paso1.metodo == 'transferencia')
      '_comprobante_ruta': paso1.comprobanteRuta,
    // v1.3.2: base explícita si el cliente siguió viniendo vencido.
    // El servidor la respeta en record_payment.
    if (paso1.basePago != null) 'base': paso1.basePago,
    // 1.25 T21: el escalón que decidió el precio y sus
    // avisos viajan al Preview (claves locales '_': la
    // confirmación las retira; no viajan en la op). Sin
    // esto, el «por qué cuesta eso» se perdía al salir del
    // diálogo y la confirmación era a ciegas.
    '_escalon': s.escalon,
    // 1.39 (G-A-19): nombre real del tipo y estándar de
    // referencia para el sello del Preview/Recibo (claves
    // locales '_': la confirmación las retira, como
    // '_escalon').
    if (s.nombreTipo != null) '_tipo_nombre': s.nombreTipo,
    if (s.montoEstandar != null) '_monto_estandar': s.montoEstandar,
    if (s.avisos.isNotEmpty) '_avisos': s.avisos,
    // F3B-05 (1.48): los datos para transferir y el
    // teléfono wa.me del cliente viajan al Preview como
    // claves de exhibición (la confirmación las retira
    // antes de encolar, como '_escalon'): el ticket de la
    // revisión por transferencia lleva la tarjeta de
    // datos dentro, sin volver a abrir el Paso 1.
    if (paso1.metodo == 'transferencia')
      '_datos_transferencia': datosTransferencia,
    if (paso1.metodo == 'transferencia')
      '_telefono_wa': telefonoEfectivoWa(cliente),
    'siguio_viniendo': paso1.basePago != null,
    'fecha': isoFechaHabana(paso1.fechaPago),
    // 1.23 (Delta Argón 5ª#1): el dueño no se debe a sí mismo —
    // TODO cobro suyo nace con 'entregado': 1 en el propio
    // payload, sea cual sea la pantalla que lo originó (ficha,
    // pago rápido, buscar, listas, papelera). Antes solo la ficha
    // lo marcaba tras recibir el payload; el cobro rápido del
    // dueño quedaba como pendiente a entregar.
    if (esDuenoCobro) 'entregado': 1,
  };
}

/// Resultado del Paso 1 del diálogo de pago: la selección
/// calculada y las elecciones que el paso puede cambiar
/// (método, comprobante, base y fecha del pago).
/// 1.30 (Oleada 10, FICHA-03): especial aplicable a un
/// periodo del motor: la fila activa de ese periodo. El
/// método NO pre-filtra (M2, verificado): solo elige qué
/// monto de la fila aplica, dentro del motor. Q2 (1.20):
/// sin fallback legacy — la columna migró a filas
/// seed_legacy_<id>, que llegan en [filas] como cualquier
/// otra tarifa. Vivía en el State del Paso 1; al salir,
/// el Paso 1 y el repetir directo comparten la búsqueda.
Map<String, dynamic>? especialParaPeriodo(
    List<Map<String, dynamic>> filas, String periodoMotor) {
  for (final f in filas) {
    if (f['activa'] == 1 && '${f['periodo']}' == periodoMotor) {
      return f;
    }
  }
  return null;
}

/// 1.30 (Oleada 10, FICHA-03): la selección de período y
/// precio de un cobro, ÚNICA para el Paso 1 interactivo
/// y para el repetir directo a la vista previa. Mapea el
/// tipo elegido al período del motor del servidor: los 4
/// fijos usan su período nativo; los personalizados van
/// como 'personalizado' (días + monto), sin cambios en el
/// servidor. v1.10.0 (Bloque 2, D6): los 4 fijos pasan por
/// calcularPrecioCobro (función ÚNICA): especial >
/// menores > Oferta > estándar. Los tipos personalizados
/// (Oferta) conservan su propio monto.
PeriodoSel periodoSelDeCobro({
  required TipoPago tipoSel,
  required String metodo,
  required int meses,
  required String diasTexto,
  required String montoTexto,
  required bool esCasa,
  required bool esMenor,
  required Map<String, double> preciosMapa,
  required List<Map<String, dynamic>> filasEspecial,
  // DIN2-5-20 (1.49): el día contra el que se juzga la
  // vigencia de la especial es la FECHA DEL PAGO elegida,
  // no siempre hoy: se podía fechar el cobro al día en que
  // la especial regía (o a un día en que aún no regía) y el
  // precio salía con la vigencia de hoy. Sin fecha (los
  // llamadores puros de test y el repetir), hoy, como antes.
  String? fechaCobro,
}) {
  final diaVigencia = fechaCobro ?? hoyHabanaIso();
  double monto;
  String periodo;
  int dias = 0;
  String escalon = 'estandar';
  List<String> avisos = const [];
  // 1.39 (G-A-19): solo la rama de tipo personalizado los
  // rellena (ver PeriodoSel.nombreTipo).
  String? nombreTipoSel;
  double? montoEstandarSel;
  final id = tipoSel.id;
  if (id == 'personalizado') {
    periodo = 'personalizado';
    dias = int.tryParse(diasTexto.trim()) ?? 0;
    monto =
        double.tryParse(montoTexto.trim().replaceAll(',', '.')) ?? 0;
  } else if (id == 'semanal' || id == 'quincenal') {
    periodo = id;
    final r = calcularPrecioCobro(
        periodo: id,
        metodo: metodo,
        esCasa: esCasa,
        esMenor: esMenor,
        precios: preciosMapa,
        especial: especialParaPeriodo(filasEspecial, id),
        hoyHabana: diaVigencia);
    monto = r.monto;
    escalon = r.escalon;
    avisos = r.avisos;
  } else if (id == 'mensual' || id == 'menores') {
    periodo = 'mensual';
    final r = calcularPrecioCobro(
        periodo: 'mensual',
        metodo: metodo,
        esCasa: esCasa,
        esMenor: esMenor,
        precios: preciosMapa,
        especial: especialParaPeriodo(filasEspecial, 'mensual'),
        hoyHabana: diaVigencia);
    monto = r.monto * meses;
    escalon = r.escalon;
    avisos = r.avisos;
  } else {
    // Tipo personalizado de Jc -> motor 'personalizado'
    // Lote 2 Argón (verificado, NO es bug): el monto es fijo por
    // diseño, igual que semanal/quincenal (que tampoco distinguen
    // método). El servidor liquida el monto del payload tal cual
    // para personalizado y tipo: (sync.py: monto_custom validado,
    // sin distinción por método), así que la vista previa y el
    // backend coinciden aunque se cambie el chip de método.
    periodo = 'personalizado';
    dias = tipoSel.dias;
    monto = tipoSel.monto;
    escalon = 'oferta';
    // 1.39 (G-A-19): el tipo personalizado viaja con su
    // nombre real y con el estándar del método (mensual
    // en efectivo, transfer en transferencia): el sello
    // «OFERTA 50 %» solo podrá salir si el monto es
    // exactamente la mitad de ese estándar.
    nombreTipoSel = tipoSel.nombre;
    // P-GES-02: sin literales 2500/2000 — el estándar de
    // referencia sale del mapa vigente; si no hay clave, el
    // sello no se juzga (null), nunca contra un precio viejo.
    montoEstandarSel = metodo == 'transferencia'
        ? preciosMapa['transfer']
        : preciosMapa['mensual'];
  }
  return PeriodoSel(
      periodo: periodo,
      // 1.19 (Argón A2): meses solo tiene sentido en mensual/
      // menores. Antes se arrastraba el contador a semanal,
      // quincenal u oferta (monto de 1 periodo con meses: 2):
      // el objeto quedaba inconsistente aunque el payload
      // ya filtrara meses a mensual.
      meses: (id == 'mensual' || id == 'menores') ? meses : 1,
      dias: dias,
      monto: monto,
      tipoId: id == 'personalizado' ? null : id,
      escalon: escalon,
      avisos: avisos,
      nombreTipo: nombreTipoSel,
      montoEstandar: montoEstandarSel);
}

/// Pieza 3 (1.48): meses que el selector «Periodo» ofrece
/// como entradas DIRECTAS junto al tipo mensual («2 meses» y
/// «3 meses»), generadas desde ese tipo. El selector «Meses:»
/// se queda como está (sigue dando 1, 2, 3, 6 y 12).
const kMesesDirectosPeriodo = [2, 3];

/// Pieza 3: ¿este tipo es el mensual del que nacen las
/// entradas directas de meses? (adulto: 'mensual'; menor:
/// 'menores', su tipo mensual sintetizado).
bool esTipoMensualDeCobro(String id) => id == 'mensual' || id == 'menores';

/// Pieza 3: valor de selector de la entrada directa de
/// [meses] del tipo [tipoId] («mensual:2»). No es un tipo
/// nuevo: al elegirla, la selección queda en el tipo base
/// con meses = N (el asiento es el de siempre: UN pago,
/// periodo mensual, meses = N).
String valorPeriodoDirecto(String tipoId, int meses) => '$tipoId:$meses';

/// Pieza 3: inversa de [valorPeriodoDirecto]; null si el
/// valor no es una entrada directa.
({String tipoId, int meses})? parsePeriodoDirecto(String valor) {
  final i = valor.lastIndexOf(':');
  if (i <= 0) return null;
  final m = int.tryParse(valor.substring(i + 1));
  if (m == null || m <= 0) return null;
  return (tipoId: valor.substring(0, i), meses: m);
}

/// Pieza 3: etiqueta de la entrada directa, en el formato de
/// la lista: «Mensualidad · 2 meses · 8.000 CUP». El precio
/// sale del motor (monto unitario vigente × meses), nunca de
/// un literal.
String etiquetaPeriodoDirecto(
        String nombreTipo, int meses, double montoUnitario) =>
    '$nombreTipo · $meses meses · ${fmtMonto(montoUnitario * meses)} CUP';

typedef _ResultadoPaso1Pago = ({
  PeriodoSel sel,
  String metodo,
  String? comprobanteRuta,
  String? basePago,
  DateTime fechaPago,
});

/// 1.30 (Oleada 7, clase B): el Paso 1 del diálogo de pago
/// como StatefulWidget propio: posee y dispone diasCtrl /
/// montoCtrl en su `dispose` (antes vivían en la función
/// global pagoDialogo y nunca se liberaban: el dispose tras
/// showDialog reventaba, regresión 2 de la v1.3.1, y dejarlos
/// al GC era la salida conocida). El resto del flujo (la
/// preparación y la pregunta de cliente vencido) sigue en
/// pagoDialogo; este paso recibe ese contexto ya calculado
/// y devuelve el resultado con Continuar.
class _DialogoPaso1Pago extends StatefulWidget {
  final Map<String, dynamic> cliente;
  final bool menor;
  final bool esCasa;
  final List<TipoPago> tipos;
  final List<TipoPago> tiposDisp;
  final List<Map<String, dynamic>> filasEspecial;
  final Map<String, double> preciosMapa;
  final bool aceptaEfectivo;
  final bool aceptaTransfer;
  // 1.37 (137-15, CAMPO-G1): datos para transferir (claves
  // bandec/bpa/movil/titular) para la tarjeta de solo
  // lectura del cobro por transferencia.
  final Map<String, String> datosTransferencia;
  final TipoPago tipoSelInicial;
  final String metodoInicialSel;
  final DateTime fechaPagoInicial;
  final String? basePagoInicial;
  const _DialogoPaso1Pago({
    required this.cliente,
    required this.menor,
    required this.esCasa,
    required this.tipos,
    required this.tiposDisp,
    required this.filasEspecial,
    required this.preciosMapa,
    required this.aceptaEfectivo,
    required this.aceptaTransfer,
    required this.datosTransferencia,
    required this.tipoSelInicial,
    required this.metodoInicialSel,
    required this.fechaPagoInicial,
    required this.basePagoInicial,
  });

  @override
  State<_DialogoPaso1Pago> createState() => _DialogoPaso1PagoState();
}

class _DialogoPaso1PagoState extends State<_DialogoPaso1Pago> {
  late Map<String, dynamic> cliente;
  late bool menor;
  late bool esCasa;
  late List<TipoPago> tipos;
  late List<TipoPago> tiposDisp;
  late List<Map<String, dynamic>> filasEspecial;
  late Map<String, double> preciosMapa;
  late bool aceptaEfectivo;
  late bool aceptaTransfer;
  late Map<String, String> datosTransferencia;
  late TipoPago tipoSel;
  int meses = 1;
  // Pieza 3 (1.48): true solo si los meses llegaron por la
  // entrada directa del selector «Periodo» («2 meses»): el
  // selector pinta esa entrada; si el usuario toca el
  // selector «Meses:» a mano, vuelve a pintar el tipo base.
  bool _periodoDirecto = false;
  late String metodo;
  // F1 (1.20): foto del comprobante (solo transferencia). Es una
  // ruta LOCAL: viaja en el resultado con clave '_comprobante_ruta'
  // y la pantalla de confirmación la convierte en
  // 'comprobante_uuid' + fila en comprobantes_pago; la ruta en sí
  // NUNCA va en el payload de la op.
  String? comprobanteRuta;
  final diasCtrl = TextEditingController();
  final montoCtrl = TextEditingController();
  late DateTime fechaPago;
  late String? basePago;

  // 1.50 B3-07: la respuesta a «¿siguió viniendo?» vive
  // EN el Paso 1 (null = aún sin responder): la pregunta
  // dejó de ser un modal no descartable antes del paso y
  // al cambiar la fecha (ver _preguntaVencido).
  bool? _siguioViniendo;

  // 20×20 T2 · S05-53: respondida la pregunta, se pliega
  // a una línea-resumen con «Cambiar»; esta bandera la
  // vuelve a desplegar sin perder la respuesta.
  bool _preguntaExpandida = false;

  @override
  void initState() {
    super.initState();
    cliente = widget.cliente;
    menor = widget.menor;
    esCasa = widget.esCasa;
    tipos = widget.tipos;
    tiposDisp = widget.tiposDisp;
    filasEspecial = widget.filasEspecial;
    preciosMapa = widget.preciosMapa;
    aceptaEfectivo = widget.aceptaEfectivo;
    aceptaTransfer = widget.aceptaTransfer;
    datosTransferencia = widget.datosTransferencia;
    tipoSel = widget.tipoSelInicial;
    metodo = widget.metodoInicialSel;
    fechaPago = widget.fechaPagoInicial;
    basePago = widget.basePagoInicial;
    _siguioViniendo = basePago == null ? null : true;
  }

  @override
  void dispose() {
    diasCtrl.dispose();
    montoCtrl.dispose();
    super.dispose();
  }

  /// La fila especial activa de un periodo del motor:
  /// delega en [especialParaPeriodo] (la comparten el
  /// Paso 1 y el repetir directo de FICHA-03).
  Map<String, dynamic>? especialPara(String periodoMotor) =>
      especialParaPeriodo(filasEspecial, periodoMotor);

  /// La selección vigente del paso: delega en
  /// [periodoSelDeCobro], la función ÚNICA que también
  /// usa el repetir directo (FICHA-03) — mismo tipo y
  /// método producen la misma selección por las dos vías.
  PeriodoSel actual() => periodoSelDeCobro(
        tipoSel: tipoSel,
        metodo: metodo,
        meses: meses,
        diasTexto: diasCtrl.text,
        montoTexto: montoCtrl.text,
        esCasa: esCasa,
        esMenor: menor,
        preciosMapa: preciosMapa,
        filasEspecial: filasEspecial,
        // DIN2-5-20: la vigencia se juzga a la fecha del
        // pago que el paso tiene elegida.
        fechaCobro: isoFechaHabana(fechaPago),
      );

  // 1.49 (A5a-04): memo de las etiquetas por (tipo, método,
  // día): los insumos del motor son fijos en la vida del
  // diálogo salvo el método, y el build pedía el precio de
  // cada tipo por rebuild y por tecla. Mismo valor, una
  // sola pasada por el motor por combinación.
  final Map<String, double?> _memoMontoEtiqueta = {};

  /// Precio que mostraría la etiqueta de un tipo en el desplegable
  /// (meses = 1): el mismo que cobraría actual() con ese tipo.
  /// 1.49 (A5a-20): null cuando el motor no puede dar un
  /// precio (PrecioNoDisponible) — la etiqueta lo dice
  /// («precio no disponible») en vez de explotar en el
  /// build del selector.
  double? montoEtiqueta(TipoPago t) {
    // 20×20 T5 · S05-55: la clave y el cálculo van a la
    // fecha del PAGO elegida (como actual(), DIN2-5-20):
    // con la fecha retrocedida, la etiqueta calculada a
    // «hoy» podía no coincidir con lo cobrado.
    final clave = '${t.id}|$metodo|${isoFechaHabana(fechaPago)}';
    if (_memoMontoEtiqueta.containsKey(clave)) {
      return _memoMontoEtiqueta[clave];
    }
    final m = _montoEtiquetaSinMemo(t);
    _memoMontoEtiqueta[clave] = m;
    return m;
  }

  double? _montoEtiquetaSinMemo(TipoPago t) {
    try {
      if (t.id == 'mensual' || t.id == 'menores') {
        return calcularPrecioCobro(
                periodo: 'mensual',
                metodo: metodo,
                esCasa: esCasa,
                esMenor: menor,
                precios: preciosMapa,
                especial: especialPara('mensual'),
                hoyHabana: isoFechaHabana(fechaPago))
            .monto;
      }
      if (t.id == 'semanal' || t.id == 'quincenal') {
        return calcularPrecioCobro(
                periodo: t.id,
                metodo: metodo,
                esCasa: esCasa,
                esMenor: menor,
                precios: preciosMapa,
                especial: especialPara(t.id),
                hoyHabana: isoFechaHabana(fechaPago))
            .monto;
      }
    } on PrecioNoDisponible {
      return null;
    }
    // Lote 2 Argón (verificado, NO es bug): los tipos personalizados
    // devuelven su monto fijo (ver comentario en actual()).
    return t.monto;
  }

  /// La etiqueta de precio de un tipo, en texto: el
  /// importe o «precio no disponible» (A5a-20).
  String precioEtiquetaDe(TipoPago t) {
    final m = montoEtiqueta(t);
    return m == null ? 'precio no disponible' : '${fmtMonto(m)} CUP';
  }

  /// Etiqueta de una entrada directa de meses («2 meses»):
  /// el monto se pide UNA vez (1.49 A5a-04; el build lo
  /// pedía dos por entrada).
  String etiquetaDirectaDe(TipoPago t, int m) {
    final monto = montoEtiqueta(t);
    return monto == null
        ? '${t.nombre} · $m meses · precio no disponible'
        : etiquetaPeriodoDirecto(t.nombre, m, monto);
  }

  /// 1.50 B3-11: el error visible del campo Días del
  /// personalizado (null = sin error que enseñar: vacío aún
  /// no es error, lo cubre el motivo de Continuar).
  String? _errorDiasPersonalizado() {
    final t = diasCtrl.text.trim();
    if (t.isEmpty) return null;
    final d = int.tryParse(t);
    if (d == null || d < 1 || d > 3650) {
      return 'Escribe entre 1 y 3650 días';
    }
    return null;
  }

  /// 1.50 B3-11: por qué Continuar está apagado, en llano
  /// (null = nada que explicar: el paso es válido o la
  /// pregunta de vencido manda, que ya se ve en su aviso).
  String? _motivoNoContinuar(PeriodoSel s) {
    if (_preguntaPendiente) return null;
    if (s.periodo != 'personalizado' || valido(s)) return null;
    final partes = <String>[
      if (diasCtrl.text.trim().isEmpty)
        'escribe los días'
      else if (_errorDiasPersonalizado() != null)
        'corrige los días',
      if (s.monto <= 0) 'escribe un monto mayor que 0',
    ];
    if (partes.isEmpty) return null;
    return 'Para continuar: ${partes.join(' y ')}.';
  }

  // 1.15 (m8): el personalizado delega en la función pura
  // (1 <= días <= 3650, monto positivo y finito).
  bool valido(PeriodoSel s) {
    if (s.periodo == 'personalizado') {
      return validoPagoPersonalizado(dias: s.dias, monto: s.monto);
    }
    return true;
  }

  /// 1.49 (A5a-20): el texto del bloqueo cuando el motor
  /// no puede dar un precio — en llano y con la puerta de
  /// arreglo, nunca la excepción cruda en pantalla.
  String _textoPrecioNoDisponible(PrecioNoDisponible e) {
    if (e.clave == 'tarifa_especial') {
      return 'La tarifa especial de este cliente no es válida '
          '(su importe está en cero o es incorrecto) y no se '
          'cobra con un precio inventado. Corrígela en '
          'Tarifas especiales antes de cobrar.';
    }
    return e.toString();
  }

  /// 1.50 B3-07: ¿el cliente está vencido a la fecha de
  /// pago elegida en el paso?
  bool get _vencidoAhora {
    final ph = normalizarFechaCobro(cliente['pagado_hasta']);
    return ph != null &&
        ph.compareTo(isoFechaHabana(fechaPago)) < 0;
  }

  /// La pregunta espera respuesta: Continuar no nace hasta
  /// responderla (como el modal de antes, pero en línea).
  bool get _preguntaPendiente =>
      _vencidoAhora && _siguioViniendo == null;

  /// 1.50 B3-07: la pregunta de cliente vencido EN LÍNEA —
  /// las dos opciones con su vencimiento calculado con el
  /// período elegido AHORA (T22), sin modal.
  Widget _preguntaVencido(PeriodoSel s) {
    final ph = normalizarFechaCobro(cliente['pagado_hasta'])!;
    final fpIso = isoFechaHabana(fechaPago);
    final diasV = diasVencidosCobro(ph, fpIso) ?? 0;
    final diasSel = _diasDe(s);
    final hastaSi = previewHastaDias(ph, diasSel,
        fechaPago: fpIso, base: ph);
    final hastaNo = previewHastaDias(ph, diasSel,
        fechaPago: fpIso);
    // S05-53: ya respondida y sin pedir cambio, la
    // pregunta va PLEGADA — una línea con la respuesta y
    // su vencimiento resultante, no el aviso entero con
    // las dos opciones y las dos fechas ocupando el paso.
    if (!_preguntaPendiente && !_preguntaExpandida) {
      return Padding(
        padding: const EdgeInsets.only(
            top: AppEspacio.sm, bottom: AppEspacio.xs),
        child: Row(
          children: [
            Icon(Icons.event_busy_rounded,
                size: 18,
                color: AppColores.textoSecundario(context)),
            const SizedBox(width: AppEspacio.sm),
            Expanded(
              child: Text(
                _siguioViniendo == true
                    ? 'Siguió viniendo · nuevo vencimiento: '
                        '${fmtFecha(hastaSi)}'
                    : 'Dejó de venir · nuevo vencimiento: '
                        '${fmtFecha(hastaNo)}',
                style: AppTexto.secundario,
              ),
            ),
            TextButton(
              onPressed: () =>
                  setState(() => _preguntaExpandida = true),
              child: const Text('Cambiar'),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(
          top: AppEspacio.sm, bottom: AppEspacio.xs),
      child: AvisoEstado(
        tipo: TipoAviso.aviso,
        icono: Icons.event_busy_rounded,
        texto: 'Venció el ${fmtFecha(ph)} '
            '(hace $diasV día${diasV == 1 ? '' : 's'}). '
            '¿Siguió viniendo después del vencimiento?\n'
            'Sí → nuevo vencimiento: ${fmtFecha(hastaSi)}\n'
            'No → nuevo vencimiento: ${fmtFecha(hastaNo)}',
        acciones: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
            ChoiceChip(
              label: const Text('Sí, siguió'),
              selected: _siguioViniendo == true,
              onSelected: (_) => setState(() {
                _siguioViniendo = true;
                basePago = ph;
                _preguntaExpandida = false;
              }),
            ),
            const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('No, dejó de venir'),
                selected: _siguioViniendo == false,
                onSelected: (_) => setState(() {
                  _siguioViniendo = false;
                  basePago = null;
                  _preguntaExpandida = false;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }


  /// 1.50 (B9b-11): la vista ampliada del comprobante —
  /// la abren la miniatura y la fila entera del adjunto
  /// (antes solo la miniatura de 40×40, sin decir que se
  /// podía ampliar).
  void _ampliarComprobante(BuildContext context) {
    showDialog<void>(
                        context: context,
                        builder: (ctx) => Dialog(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                // 1.49 (A5a-11): la vista ampliada
                                // acota la decodificación al ancho
                                // físico de la pantalla (como la
                                // miniatura ya hacía): antes decodificaba
                                // la foto a resolución completa en
                                // pleno cobro. La imagen mostrada es
                                // la misma (BoxFit.contain sobre el
                                // mismo archivo).
                                child: Image.file(
                                    File(comprobanteRuta!),
                                    fit: BoxFit.contain,
                                    cacheWidth: (MediaQuery.sizeOf(context)
                                                .width *
                                            MediaQuery.devicePixelRatioOf(
                                                context))
                                        .round()),
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('Cerrar'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
  }

  @override
  Widget build(BuildContext context) {
    // 1.49 (A5a-20 · CRÍTICA): el motor lanza
    // PrecioNoDisponible ante una tarifa especial
    // inválida en el espejo (monto 0, negativo o no
    // finito) y el pre-chequeo de apertura solo
    // comprobaba la EXISTENCIA de las claves: la
    // excepción explotaba dentro del build y el cliente
    // quedaba incobrable tras una pantalla de error.
    // Ahora el diálogo se bloquea y lo dice — lo que
    // P-GES-02 promete — y Continuar no existe en ese
    // estado.
    PeriodoSel? selSegura;
    PrecioNoDisponible? bloqueoPrecio;
    try {
      selSegura = actual();
    } on PrecioNoDisponible catch (e) {
      bloqueoPrecio = e;
    }
    if (selSegura == null) {
      return DialogoApp(
        titulo: 'Pago — ${cliente['nombre']}',
        iconoTitulo: Icons.payments_rounded,
        contenido: Text(_textoPrecioNoDisponible(bloqueoPrecio!),
            style: AppTexto.secundario),
        acciones: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cerrar')),
        ],
      );
    }
    final s = selSegura;
    final fpIso = isoFechaHabana(fechaPago);
    final nuevo = previewHastaDias(
        // 1.15 (C2): vencimiento normalizado a día Habana.
        normalizarFechaCobro(cliente['pagado_hasta']),
        _diasDe(s),
        fechaPago: fpIso, base: basePago);
    return DialogoApp(
      titulo: 'Pago — ${cliente['nombre']}',
      iconoTitulo: Icons.payments_rounded,
      // CAMPO-G15 (1.38): SIN SingleChildScrollView propio.
      // DialogoApp ya envuelve el contenido en el suyo
      // (componentes.dart); dos desplazables anidados en el
      // mismo eje dejan el interno con maxScrollExtent = 0
      // quedándose TODOS los gestos de arrastre, y el
      // externo —el que desborda de verdad— nunca recibe el
      // gesto: la hoja «volvía a tirar hacia arriba» y la
      // tarjeta de datos de transferencia del fondo (la BPA)
      // quedaba inalcanzable. Un solo desplazable: el de
      // DialogoApp.
      contenido: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1.36 H-C2 (136-610): vencimiento por el helper
            // de la casa (acepta dinámico, convierte ISO con
            // hora a día Habana) y «Sin vencimiento» si no hay.
            Builder(builder: (_) {
              final vence =
                  normalizarFechaCobro(cliente['pagado_hasta']);
              return Text(vence == null
                  ? 'Sin vencimiento'
                  : 'Vence: ${fmtFecha(vence)}');
            }),
            // v1.0.14: aviso de precio reducido para menores.
            // 1.35 (UI-11): con el aviso de la casa.
            if (menor)
              Padding(
                padding: const EdgeInsets.only(
                    top: AppEspacio.sm, bottom: AppEspacio.xs),
                child: AvisoEstado(
                  tipo: TipoAviso.info,
                  icono: Icons.child_care_rounded,
                  // 20×20 T5 · S05-56: el importe es el
                  // CALCULADO para el método y la fecha
                  // elegidos (montoEtiqueta), no el monto
                  // crudo del tipo — y sin tipo 'menores'
                  // no se anuncia la cifra de OTRO tipo:
                  // el aviso sale sin importe.
                  texto: () {
                    TipoPago? tm;
                    for (final t in tipos) {
                      if (t.id == 'menores') tm = t;
                    }
                    final calc = tm == null ? null : montoEtiqueta(tm);
                    return calc == null
                        ? 'Menor de 18: rige la tarifa de menores.'
                        : 'Menor de 18: precio especial '
                            '${fmtMonto(calc)} CUP/mes.';
                  }(),
                ),
              ),
            // v1.0.14: aviso claro si paga por adelantado
            Builder(builder: (_) {
              // 1.15 (C2): vencimiento normalizado a día Habana.
              final ph =
                  normalizarFechaCobro(cliente['pagado_hasta']);
              if (ph != null && ph.compareTo(fpIso) > 0) {
                // Yunque B (YB-CLI-08): días en UTC vía
                // fechaIsoEstricta (antes: resta de
                // medianoches locales, con el desfase del
                // cambio de hora).
                final phD = fechaIsoEstricta(ph);
                final fpD = fechaIsoEstricta(fpIso);
                final diasRest = (phD != null && fpD != null)
                    ? phD.difference(fpD).inDays
                    : 0;
                // 1.35 (UI-11): con el aviso de la casa.
                return Padding(
                  padding: const EdgeInsets.only(
                      top: AppEspacio.sm, bottom: AppEspacio.xs),
                  child: AvisoEstado(
                    tipo: TipoAviso.exito,
                    icono: Icons.check_circle_rounded,
                    texto: 'Tiene $diasRest '
                        '${diasRest == 1 ? 'día vigente' : 'días vigentes'}. '
                        'No se pierden: el nuevo período '
                        'empieza al vencer.',
                  ),
                );
              }
              return const SizedBox.shrink();
            }),
            // 1.50 B3-07: la pregunta de vencido, en línea
            // sobre el selector de fecha (su respuesta define
            // la base que el Resumen ya aplica).
            if (_vencidoAhora) _preguntaVencido(s),
            const SizedBox(height: 8),
            // Selector de fecha del pago (v1.1)
            InkWell(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: fechaPago,
                  firstDate: DateTime(2020),
                  // 1.15 (C1): límite del selector en fecha Habana.
                  lastDate: ahoraHabana(),
                  helpText: 'Fecha del pago',
                );
                if (picked == null) return;
                // 1.50 B3-07: al cambiar la fecha, la decisión
                // anterior se invalida y la pregunta de
                // vencido vuelve a nacer EN LÍNEA en el paso
                // (sin el segundo modal no descartable que
                // interrumpía antes de ver precio y período):
                // si con la fecha nueva ya no está vencido, la
                // pregunta ni aparece y la base queda null.
                if (mounted) {
                  setState(() {
                    fechaPago = picked;
                    basePago = null;
                    _siguioViniendo = null;
                  });
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppEspacio.md, vertical: 10),
                decoration: BoxDecoration(
                  border: Border.all(
                      color: AppColores.borde(context)),
                  borderRadius: BorderRadius.circular(AppRadio.sm),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_rounded, size: 18),
                    const SizedBox(width: 8),
                    // 1.40 (ADJ-SISG-06): la fecha CEDE con
                    // elipsis antes de empujar el lápiz
                    // fuera del campo (la fila desbordaba
                    // con la escala y el ancho del diálogo).
                    Expanded(
                      child: Text(
                        'Pagado el: ${fechaPago.day.toString().padLeft(2, '0')}/'
                        '${fechaPago.month.toString().padLeft(2, '0')}/'
                        '${fechaPago.year}',
                        style: AppTexto.subtitulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Corrección ronda 3 (Neon,
                    // gestion-tipo-sis): hueco entre la fecha
                    // y el lápiz — al elipsar, el texto tocaba
                    // el icono (la cesión se llevó el Spacer
                    // sin dejar separación).
                    const SizedBox(width: 8),
                    Icon(Icons.edit_rounded,
                        size: 16,
                        color: AppColores.textoSecundario(context)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text('Método:'), // 1.48 (F2A-15): el método que determina el precio se elige ANTES de enseñar precios — el selector sube sobre el de Período (029).
            // 1.50 (B9b-03): con UN solo método aceptado no
            // hay elección que pintar — un chip solitario
            // «elegido» finge una opción que no existe; el
            // método único se dice como dato fijo. (La
            // referencia falsa «elegido abajo» ya la cerró
            // B3-08; el SelectorIron del gasto es decisión
            // cerrada F2G-02 y no se toca.)
            if (aceptaEfectivo && aceptaTransfer)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ChoiceChip(
                      label: const Text('Efectivo'),
                      avatar: const Icon(Icons.payments_rounded,
                          size: 18),
                      selected: metodo == 'efectivo',
                      onSelected: (_) =>
                          setState(() => metodo = 'efectivo')),
                  const SizedBox(width: 8),
                  ChoiceChip(
                      label: const Text('Transferencia'),
                      avatar: const Icon(
                          Icons.smartphone_rounded,
                          size: 18),
                      selected: metodo == 'transferencia',
                      onSelected: (_) => setState(
                          () => metodo = 'transferencia')),
                ],
              )
            else
              Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: AppEspacio.sm),
                child: Text(
                    metodo == 'efectivo'
                        ? 'Efectivo (único método aceptado)'
                        : 'Transferencia (único método aceptado)',
                    style: AppTexto.subtitulo),
              ),
            const Text('Período:'),
            SelectorIron<String>(
              // Pieza 3 (1.48): si los meses vinieron de la
              // entrada directa, el selector pinta ESA entrada
              // («mensual:2»); en cualquier otro caso, el tipo
              // base, como siempre.
              valor: (_periodoDirecto &&
                      esTipoMensualDeCobro(tipoSel.id) &&
                      kMesesDirectosPeriodo.contains(meses))
                  ? valorPeriodoDirecto(tipoSel.id, meses)
                  : tipoSel.id,
              tituloPanel: 'Período',
              opciones: [
                // v1.3.1 (Argón): tiposDisp ya excluye 'mensual' si
                // menor == true; value y items siempre coinciden.
                for (final t in tiposDisp) ...[
                  OpcionSelector(
                      t.id,
                      // 1.25 T117 (F1-89): los días del tipo
                      // van en la etiqueta (dos tipos con
                      // igual monto y distinta duración ya
                      // no se confunden). Mismo arreglo que
                      // en Inscribir (F1-62).
                      '${t.nombre} · ${t.dias} días · ${precioEtiquetaDe(t)}'),
                  // Pieza 3 (1.48): las entradas directas de
                  // 2 y 3 meses nacen del tipo mensual (para
                  // el menor, de «Mensualidad menores»), con
                  // el precio del motor × meses. NUNCA son
                  // preselección: el diálogo sigue abriendo
                  // en el tipo base con 1 mes (los menores,
                  // en su mensualidad de siempre).
                  if (esTipoMensualDeCobro(t.id))
                    for (final m in kMesesDirectosPeriodo)
                      OpcionSelector(valorPeriodoDirecto(t.id, m),
                          etiquetaDirectaDe(t, m)),
                ],
                const OpcionSelector(
                    'personalizado', 'Personalizado…'),
              ],
              alCambiar: (v) => setState(() {
                // Pieza 3: entrada directa de meses → el tipo
                // base queda elegido con meses = N (el
                // selector «Meses:» mostrará ese mismo N).
                final directo =
                    v == null ? null : parsePeriodoDirecto(v);
                if (directo != null &&
                    esTipoMensualDeCobro(directo.tipoId)) {
                  tipoSel = tiposDisp.firstWhere(
                      (t) => t.id == directo.tipoId,
                      orElse: () => tiposDisp.first);
                  meses = directo.meses;
                  _periodoDirecto = true;
                  // 20×20 T3 · S05-61: diasCtrl/montoCtrl
                  // NO se limpian — son el borrador del
                  // personalizado y solo se leen cuando el
                  // tipo elegido es «personalizado»: cambiar
                  // de Período y volver conserva lo tecleado.
                  return;
                }
                _periodoDirecto = false;
                // v1.3.1: resetear meses al cambiar de tipo
                // (los días/monto del personalizado se
                // conservan como borrador: S05-61).
                meses = 1;
                if (v == 'personalizado') {
                  tipoSel = const TipoPago(
                      id: 'personalizado',
                      nombre: 'Personalizado',
                      monto: 0,
                      dias: 0);
                } else {
                  tipoSel = tiposDisp.firstWhere((t) => t.id == v,
                      orElse: () => tiposDisp.first);
                }
              }),
            ),
            // 1.25 T117 (F1-90): cambiar el método reescribe
            // el precio de las opciones (2000 ↔ 2500 en la
            // mensualidad estándar); se dice junto al
            // desplegable en vez de que el precio «cambie
            // solo» al tocar el chip de método.
            // 1.50 B3-08: el método se elige ARRIBA (F2A-15
            // lo subió sobre Período) — la línea que aún
            // decía «elegido abajo» quedó caducada y
            // contradecía la pantalla que se está viendo.
            const Text(
              'El precio de cada opción depende del método '
              'de pago elegido arriba.',
              style: AppTexto.secundario,
            ),
            // Selector de meses para mensual/menores.
            // 1.50 B3-09: con la entrada directa de Período
            // («Mensualidad · 2 meses») el selector «Meses:»
            // NO se pinta — eran dos controles activos para
            // la misma variable con sincronización en un
            // solo sentido; la entrada directa ya dice los
            // meses y su precio. Al elegir el tipo base en
            // el desplegable, el selector vuelve.
            if ((tipoSel.id == 'mensual' ||
                    tipoSel.id == 'menores') &&
                !_periodoDirecto) ...[
              const SizedBox(height: 8),
              const Text('Meses:'),
              SelectorIron<int>(
                valor: meses,
                tituloPanel: 'Meses',
                opciones: [
                  for (final m in [1, 2, 3, 6, 12])
                    OpcionSelector(m, '$m mes${m == 1 ? '' : 'es'}'),
                ],
                // Pieza 3: tocar «Meses:» a mano devuelve el
                // selector «Periodo» al tipo base (las dos
                // vías quedan sincronizadas en un sentido:
                // la entrada directa fija Meses; Meses a mano
                // deshace la entrada directa, no al revés).
                alCambiar: (v) => setState(() {
                  meses = v ?? 1;
                  _periodoDirecto = false;
                }),
              ),
            ],
            if (tipoSel.id == 'personalizado') ...[
              const SizedBox(height: 8),
              TextField(
                controller: diasCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly
                ],
                // 1.50 B3-11: el error va EN el campo — antes
                // los días inválidos solo apagaban Continuar
                // sin decir por qué en ningún sitio.
                decoration: InputDecoration(
                    labelText: 'Días',
                    border: const OutlineInputBorder(),
                    errorText: _errorDiasPersonalizado()),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              // 1.32 (O2F2, Pieza 4): el monto del cobro
              // personalizado se teclea con el pad del
              // mostrador, con los importes rápidos del
              // plano. El parseo y la validación de siempre
              // leen montoCtrl igual que antes (el pad solo
              // compone dígitos y un punto; lo inválido sigue
              // cayendo a inválido, nunca se cobra). El campo
              // Días queda con teclado: es un conteo de días,
              // no dinero.
              CampoMontoPad(
                etiqueta: 'Monto (CUP)',
                valor: montoCtrl.text,
                sufijo: 'CUP',
                onTap: () async {
                  final v = await mostrarHojaMontoPad(
                    context,
                    titulo: 'Monto del cobro (CUP)',
                    valorInicial: montoCtrl.text,
                    sufijo: 'CUP',
                    rapidos: const [
                      (etiqueta: '200', valor: '200'),
                      (etiqueta: '600', valor: '600'),
                      (etiqueta: '1 200', valor: '1200'),
                      (etiqueta: '1 500', valor: '1500'),
                      (etiqueta: '2 000', valor: '2000'),
                      (etiqueta: '2 500', valor: '2500'),
                    ],
                  );
                  if (v == null || !mounted) return;
                  montoCtrl.text = v;
                  setState(() {});
                },
              ),
            ],
            // 1.50 B3-10: el Resumen va ANTES de los datos
            // para transferir y de la foto del comprobante
            // (era el pie enterrado tras ellos): primero se
            // confirma cuánto y hasta cuándo, luego lo demás.
            const SizedBox(height: 12),
            // 1.25 T117 (F1-88): el pie es el «Resumen» (el
            // encabezado «Período:» ya vive sobre el
            // desplegable; repetirlo aquí duplicaba la
            // etiqueta sin añadir nada).
            const Text('Resumen', style: AppTexto.subtitulo),
            Text(_etiquetaPeriodo(s)),
            // 1.36 (136-301/314): el monto del resumen iba
            // con un TextStyle desnudo que resolvía a 13,
            // bajo el cuerpo: ahora es cifraFila.
            // 1.36 H-B2 (136-611): el monto y el vencimiento
            // del resumen cruzan al cambiar método/meses/
            // período, no saltan de golpe.
            AnimatedSwitcher(
              duration:
                  AppMovimiento.resuelta(context, AppMovimiento.corta),
              child: Column(
                key: ValueKey('${s.monto}|$nuevo'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1.48 (F2A-15): en el Resumen el dinero
                  // manda — el monto va en rango de título,
                  // no al mismo peso que el vencimiento
                  // (029).
                  // 1.50 B3-11: sin monto tecleado, el
                  // Resumen no afirma «Monto: 0 CUP» como
                  // si fuera la cifra del cobro.
                  Text(
                      s.monto > 0
                          ? 'Monto: ${fmtMonto(s.monto)} CUP'
                          : 'Monto: falta el importe',
                      style: AppTexto.displayPequeno),
                  // 20×20 T3 · S05-64: sin importe válido
                  // no hay vencimiento que anunciar — la
                  // fila no promete una fecha calculada
                  // sobre un monto que falta.
                  Text(
                      s.monto > 0
                          ? 'Nuevo vencimiento: ${fmtFecha(nuevo)}'
                          : 'Nuevo vencimiento: se calcula '
                              'cuando pongas el importe',
                      style: AppTexto.cifraFila),
                ],
              ),
            ),
            // v1.10.0 (Bloque 2, D6): chip + avisos del escalón
            // que decidió el precio (no bloquean, informan).
            // 1.25 T117 (F1-84): el chip sale para TODO escalón
            // no estándar — antes solo la tarifa especial lo
            // tenía y el «por qué cuesta eso» de menores y de
            // la oferta se perdía (el Preview sí lo mostraba).
            if (s.escalon != 'estandar')
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.xs),
                child: Chip(
                  label: Text(s.escalon == 'especial'
                      ? 'Tarifa especial'
                      : s.escalon == 'menores'
                          ? 'Tarifa de menores'
                          : s.escalon == 'oferta'
                              ? 'Oferta'
                              : s.escalon),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            for (final a in s.avisos)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(a,
                    // 1.23 (Delta Argón 6ª): naranja de la
                    // casa adaptativo en vez de Colors.orange.
                    style: AppTexto.secundario
                        .copyWith(color: AppColores.textoNaranja(context))),
              ),
            // 1.50 B3-11: el motivo de Continuar apagado,
            // dicho en el paso (un botón muerto sin motivo
            // se leía como un fallo de la app).
            if (_motivoNoContinuar(s) != null)
              Padding(
                padding: const EdgeInsets.only(top: AppEspacio.sm),
                child: Text(_motivoNoContinuar(s)!,
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.alertaTexto(context))),
              ),
            const SizedBox(height: 8),
            // F1 (1.20): comprobante opcional de la
            // transferencia (foto de la captura del banco).
            if (metodo == 'transferencia') ...[
              const SizedBox(height: 8),
              // 1.37 (137-15, CAMPO-G1): los datos para
              // transferir a la vista del staff dentro del
              // propio cobro, con el envío al cliente por
              // WhatsApp/SMS (solo lectura; sin tarjetas
              // configuradas la tarjeta no se pinta).
              TarjetaDatosTransferir(
                bandec: datosTransferencia['bandec'] ?? '',
                bpa: datosTransferencia['bpa'] ?? '',
                movil: datosTransferencia['movil'] ?? '',
                titular: datosTransferencia['titular'] ?? '',
                telefonoClienteWa: telefonoEfectivoWa(cliente),
                // 1.38 (ARGON-137 B6): monto aún en 0 (el
                // Personalizado sin teclear) → sin importe
                // en el mensaje, nunca «(0 CUP)».
                montoTxt: s.monto > 0 ? fmtMonto(s.monto) : '',
                // 1.50 A5b-25: el concepto real del periodo.
                concepto: conceptoMensajeTransferencia(s.periodo),
              ),
              const SizedBox(height: 8),
              if (comprobanteRuta == null)
                OutlinedButton.icon(
                  // 1.50 (B9b-11): el botón de adjuntar va
                  // a lo ancho, como las acciones del paso —
                  // no a su ancho intrínseco en una esquina.
                  style: OutlinedButton.styleFrom(
                      minimumSize:
                          const Size(double.infinity, 48)),
                  icon: const Icon(Icons.add_a_photo_rounded,
                      size: 18),
                  label: const Text(
                      'Adjuntar foto del comprobante'),
                  onPressed: () async {
                    // SL-4 · G10-4: el origen se elige con el
                    // diálogo de la casa (DialogoApp, el mismo
                    // de la foto de la ficha), no con un
                    // SimpleDialog crudo. Mismo comportamiento:
                    // devuelve 'camera' o 'gallery'.
                    final origen = await showDialog<String>(
                      context: context,
                      builder: (c2) => DialogoApp(
                        titulo: 'Foto del comprobante',
                        iconoTitulo: Icons.photo_camera_rounded,
                        // 1.50 (B9b-09): la salida se VE —
                        // «Cancelar» explícito, no solo el
                        // toque fuera invisible.
                        acciones: [
                          BotonSecundario(
                            texto: 'Cancelar',
                            expandido: false,
                            onPressed: () =>
                                Navigator.pop(c2),
                          ),
                        ],
                        contenido: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ListTile(
                              leading: const Icon(
                                  Icons.photo_camera_rounded,
                                  size: 24),
                              title: const Text('Tomar foto'),
                              onTap: () =>
                                  Navigator.pop(c2, 'camera'),
                            ),
                            ListTile(
                              leading: const Icon(
                                  Icons.photo_library_rounded,
                                  size: 24),
                              title: const Text(
                                  'Elegir de la galería'),
                              onTap: () =>
                                  Navigator.pop(c2, 'gallery'),
                            ),
                          ],
                        ),
                      ),
                    );
                    if (origen == null) return;
                    if (!context.mounted) return;
                    // Cierre §17 (×10): por la vía segura de la
                    // casa (foto_elegir.dart) — try/catch con
                    // aviso visible, recuperación con
                    // retrieveLostData y guarda anti-doble-toque.
                    // Era un pickImage pelado en el flujo de
                    // cobro diario: el patrón del fallo de
                    // campo 2026-11-07 (selector colgado = toque
                    // muerto en silencio).
                    final img = await elegirFotoSegura(
                      context,
                      origen: origen == 'camera'
                          ? ImageSource.camera
                          : ImageSource.gallery,
                    );
                    if (img == null) return;
                    setState(() => comprobanteRuta = img.path);
                  },
                )
              else
                Row(
                  children: [
                    // 1.48 (F2A-15): la miniatura del
                    // comprobante se puede AMPLIAR al tocarla
                    // — una miniatura de 40×40 no certifica
                    // nada (029).
                    GestureDetector(
                      onTap: () => _ampliarComprobante(context),
                      child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.file(
                        File(comprobanteRuta!),
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                        // 1.34 Campo 2 (P-1): miniatura de
                        // 40 dp con la decodificación acotada.
                        cacheWidth: (80 *
                                MediaQuery.devicePixelRatioOf(context))
                            .round(),
                        errorBuilder:
                            (context, error, stackTrace) =>
                                const Icon(
                                    Icons.image_rounded,
                                    size: 40),
                      ),
                    ),
                    ),
                    const SizedBox(width: 8),
                    // 1.50 (B9b-11): la fila entera (texto
                    // incluido) amplía, y el zoom se ANUNCIA
                    // con su icono — no solo la miniatura.
                    Expanded(
                      child: InkWell(
                        onTap: () => _ampliarComprobante(context),
                        child: const Row(
                          children: [
                            Text('Comprobante adjunto'),
                            SizedBox(width: AppEspacio.xs),
                            Icon(Icons.zoom_in_rounded, size: 18),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                          Icons.delete_outline_rounded),
                      tooltip: 'Quitar comprobante',
                      onPressed: () {
                        // 20×20 T3 · S05-69: quitar el
                        // comprobante en pleno cobro sale
                        // con Deshacer en el aviso — antes
                        // la papelera lo quitaba al
                        // instante, sin separación ni
                        // vuelta atrás (el fichero no se
                        // borra: solo se suelta la ruta).
                        final quitada = comprobanteRuta;
                        setState(() => comprobanteRuta = null);
                        if (quitada != null) {
                          mostrarSnackControladoEnMessenger(
                            ScaffoldMessenger.of(context),
                            'Comprobante quitado',
                            accion: 'Deshacer',
                            alAccion: () {
                              if (mounted) {
                                setState(
                                    () => comprobanteRuta = quitada);
                              }
                            },
                          );
                        }
                      },
                    ),
                  ],
                ),
            ],
          ],
      ),
      acciones: [
        // 1.50 (B9b-08): las acciones del paso son los
        // BOTONES DE LA CASA, como en DialogoApp.confirmar
        // — fuera el TextButton/ElevatedButton con receta
        // propia (era el diálogo de dinero con la receta
        // distinta de los cuatro).
        BotonSecundario(
            texto: 'Cancelar',
            expandido: false,
            onPressed: () => Navigator.pop(context)),
        BotonPrimario(
            texto: 'Continuar',
            expandido: false,
            onPressed:
                (valido(s) && !_preguntaPendiente)
                    ? () => Navigator.pop(context, (
              sel: s,
              metodo: metodo,
              comprobanteRuta: comprobanteRuta,
              basePago: basePago,
              fechaPago: fechaPago,
            )) : null),
      ],
    );
  }
}

