/// 📊 Exportar Excel (CSV) desde la APK.
/// Genera CSV y los comparte con share_plus: clientes, pagos del
/// mes, ventas del mes, catálogo de suplementos y nómina del mes.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../adelantos.dart';
import '../auth.dart';
import '../caja_reglas.dart';
import '../cliente_protegido.dart';
import '../localdb.dart';
import '../negocio.dart'
    show esPagoAnulado, fmtMonto, totalVentaRegistrado;
import '../nomina_bonos.dart';
import '../nomina_calc.dart';
import '../perfil.dart';
import '../tiempo.dart';
import 'cuentas_por_cobrar.dart' show esFiadoPendienteVenta;
import 'historial_ventas.dart' show nombreVendedorVentaSuplemento;

/// CSV de exportación (cabecera + filas). 1.29 (Oleada 6,
/// D-B3-08): las celdas que empiezan por `=`, `+`, `-` o
/// `@` se neutralizan con un prefijo de comilla — sin eso,
/// un nombre de cliente como «=2+5» se abría en Excel como
/// una FÓRMULA viva (inyección de fórmulas por un dato que
/// teclea un humano). Y `\r` también dispara el
/// entrecomillado: un retorno suelto rompía la fila al
/// abrir el archivo. Pública para poder fijarla con tests,
/// como los demás helpers puros de este archivo.
String csvDeExportacion(List<String> cabecera, List<List<String>> filas) {
  String esc(String s) {
    var v = s;
    // A10-06·o: el tryParse solo corre para las celdas que
    // podrían neutralizarse (las que empiezan por =, +, -
    // o @); el resto no lo paga.
    // 1.36 H-C3 (136-1037, GF-073): la neutralización es
    // solo para celdas de TEXTO: un número negativo
    // («-50») es un dato, no una fórmula, y salía como
    // texto en la hoja.
    if (v.isNotEmpty &&
        (v.startsWith('=') ||
            v.startsWith('+') ||
            v.startsWith('-') ||
            v.startsWith('@')) &&
        num.tryParse(v) == null) {
      v = "'$v";
    }
    if (v.contains(',') ||
        v.contains('"') ||
        v.contains('\n') ||
        v.contains('\r')) {
      return '"${v.replaceAll('"', '""')}"';
    }
    return v;
  }

  final sb = StringBuffer();
  sb.writeln(cabecera.map(esc).join(','));
  for (final f in filas) {
    sb.writeln(f.map(esc).join(','));
  }
  return sb.toString();
}

/// Venta anulada (misma regla que el Extracto): no viaja en la hoja
/// de ventas. PURO. A prueba de tipos: el espejo puede traer 1, 1.0
/// o true según el origen.
bool esVentaAnulada(Map<String, dynamic> v) {
  bool marca(dynamic x) => x == 1 || x == true;
  return marca(v['anulada']) ||
      marca(v['anulado']) ||
      '${v['estado'] ?? ''}' == 'anulada';
}

/// Yunque R5-M3-1: ¿el pago viaja en la hoja de pagos del
/// mes? Aplica los filtros canónicos de `pagosDelPeriodo`
/// (negocio.dart): la Cuenta a la Casa nunca suma en
/// ingresos, las cortesías/promos no son pagos, y un pago
/// cuya anulación sigue en cola ya no es dinero. Sin esto,
/// la hoja incluía montos que ninguna pantalla de la app
/// muestra y quien sumaba el CSV obtenía un mes inflado.
/// PURO.
bool pagoExportable(Map<String, dynamic> p, Set<int> casas,
    Set<int> anuladosEnCola) {
  final metodo = '${p['metodo'] ?? ''}'.toLowerCase();
  if (metodo == 'cortesia' || metodo == 'promo') return false;
  if (p['casa'] == 1 || p['casa'] == true) return false;
  final cid = (p['cliente_id'] as num?)?.toInt() ??
      int.tryParse('${p['cliente_id'] ?? ''}');
  if (cid != null && casas.contains(cid)) return false;
  if (esPagoAnulado(p, anuladosEnCola)) return false;
  return true;
}

/// Filas de la hoja de ventas del mes (PURO): solo el mes [pref],
/// sin anuladas y sin compradores protegidos (misma privacidad que
/// la hoja de pagos). Columnas: fecha, producto, cantidad, monto,
/// moneda, comprador, vendedor.
List<List<String>> filasVentasMes(
  List<Map<String, dynamic>> ventas,
  Map<int, String> nombreProducto,
  String pref,
  Set<int> protegidos,
) {
  final out = <List<String>>[];
  for (final v in ventas) {
    if (!'${v['fecha'] ?? ''}'.startsWith(pref)) continue;
    if (esVentaAnulada(v)) continue;
    // Yunque R5-M3-2: el fiado sin saldar no es una venta
    // cobrada (la vía canónica ventasSuplementosCup lo
    // excluye): no viaja en la hoja del mes.
    if (esFiadoPendienteVenta(v)) continue;
    final cid = (v['cliente_id'] as num?)?.toInt() ??
        (v['fiado_cliente_id'] as num?)?.toInt();
    if (cid != null && protegidos.contains(cid)) continue;
    final prodId = (v['suplemento_id'] as num?)?.toInt();
    out.add([
      '${v['fecha'] ?? ''}',
      prodId != null
          ? (nombreProducto[prodId] ?? 'Producto $prodId')
          : 'Producto',
      '${(v['cantidad'] as num?)?.toInt() ?? 0}',
      // Yunque 2.34 (C-3): el total REGISTRADO manda
      // (totalVentaRegistrado). La tabla del servidor no
      // trae columna `total` en la fila del espejo, así que
      // el fallback viejo (el precio unitario, sin multiplicar
      // por la cantidad) era el camino COMÚN: la hoja
      // entregada al dueño sub-declaraba cada venta múltiple.
      fmtMonto(totalVentaRegistrado(v)),
      '${v['moneda'] ?? 'CUP'}',
      '${v['comprador_nombre'] ?? ''}',
      // Yunque 1.34 (C2-1): la columna se titula «vendedor» y
      // llevaba al COBRADOR (registrado_por): el error C5
      // seguía vivo en la exportación. Manda el criterio de
      // la casa (vendedor; el registrador solo de respaldo).
      nombreVendedorVentaSuplemento(v),
    ]);
  }
  return out;
}

/// Filas del catálogo de suplementos (PURO): nombre, categoría,
/// precio oficial, stock.
List<List<String>> filasSuplementos(
  List<Map<String, dynamic>> suplementos,
  Map<int, String> nombreCategoria,
) {
  return [
    for (final s in suplementos)
      [
        '${s['nombre'] ?? ''}',
        nombreCategoria[(s['categoria_id'] as num?)?.toInt()] ?? '',
        '${s['precio_oficial'] ?? s['precio'] ?? ''}',
        '${(s['stock'] as num?)?.toInt() ?? 0}',
      ]
  ];
}

/// Fila de nómina del mes para un entrenador (PURO) a partir de su
/// MesLibroAdelantos del mes: entrenador, clientes base, bruto,
/// comisiones, bonos, devengado, adelantos, deuda entrante, neto,
/// a pagar, liquidada.
///
/// 1.39 (G7-01, nº 21): los clientes base salen de [clientesBase]
/// — el conteo/foto del MES EXPORTADO que pasa el llamador —,
/// nunca de dividir el bruto por la tarifa VIVA de hoy: si la
/// tarifa subió desde que el mes se liquidó, la división
/// inventaba otra base (bruto de foto 13.500 con tarifa viva
/// 200 → 68 clientes en vez de los 90 reales a 150). Solo si el
/// llamador no trae conteo se cae a la división de siempre.
List<String> filaNominaMes(
  String nombre,
  MesLibroAdelantos libro,
  double tarifa, {
  bool liquidada = false,
  int? clientesBase,
}) {
  final base = clientesBase ??
      (tarifa > 0 ? (libro.bruto / tarifa).round() : 0);
  // F2G-04 (119-10): el dinero de la hoja va con el formateador
  // de la casa (fmtMonto), no con un formateador local distinto.
  return [
    nombre,
    '$base',
    fmtMonto(libro.bruto),
    fmtMonto(libro.comisiones),
    fmtMonto(libro.bonos),
    fmtMonto(libro.devengado),
    fmtMonto(libro.adelantos),
    fmtMonto(libro.deudaEntrante),
    fmtMonto(libro.neto),
    fmtMonto(libro.aPagar),
    liquidada ? 'sí' : 'no',
  ];
}

/// 1.49 (A10-05·o): los cuatro CSV «puros» de la
/// exportación (clientes, pagos, ventas y suplementos)
/// construidos en un ISOLATE con `compute`: antes se
/// armaban las listas de filas y los CSV completos en el
/// isolate principal, bloqueando la UI al crecer el
/// histórico. Función de nivel superior con entradas y
/// salidas enviables (filas del espejo ya leídas y textos
/// CSV); las reglas de cada hoja son las de siempre
/// (protegidos fuera, filtros canónicos de pagos,
/// filasVentasMes/filasSuplementos sin tocar).
({String clientes, String pagos, String ventas, String suplementos})
    csvBasicosExportacion(
        ({
          List<Map<String, dynamic>> clientes,
          List<Map<String, dynamic>> pagosMes,
          Set<int> protegidos,
          Set<int> casas,
          Set<int> anuladosCola,
          List<Map<String, dynamic>> ventas,
          List<Map<String, dynamic>> suplementos,
          Map<int, String> nombreCat,
          String pref,
        }) e) {
  final csvClientes = csvDeExportacion(
    ['nombre', 'carnet', 'telefono', 'estado', 'pagado_hasta'],
    [
      // v1.8.0: la cáscara de una baja conservando estadísticas
      // no es una persona exportable (sin datos y fuera de toda
      // lista); sus pagos sí viajan en la hoja de pagos.
      for (final c in e.clientes)
        if (!LocalDb.esEliminadoDe(c) && !clienteEstaProtegido(c))
          [
            '${c['nombre'] ?? ''}',
            '${c['carnet'] ?? ''}',
            '${c['telefono'] ?? c['movil'] ?? ''}',
            '${c['estado'] ?? ''}',
            '${c['pagado_hasta'] ?? ''}',
          ]
    ],
  );
  final nombreCliente = <int, String>{
    for (final c in e.clientes)
      if ((c['id'] as num?)?.toInt() != null)
        (c['id'] as num).toInt(): '${c['nombre'] ?? ''}'
  };
  final csvPagos = csvDeExportacion(
    ['fecha', 'cliente', 'monto', 'metodo'],
    [
      for (final p in e.pagosMes)
        if (!e.protegidos.contains((p['cliente_id'] as num?)?.toInt()) &&
            pagoExportable(p, e.casas, e.anuladosCola))
          [
            '${p['fecha'] ?? ''}',
            nombreCliente[(p['cliente_id'] as num?)?.toInt()] ?? '',
            '${p['monto'] ?? ''}',
            '${p['metodo'] ?? ''}',
          ]
    ],
  );
  final nombreProd = <int, String>{
    for (final s in e.suplementos)
      if ((s['id'] as num?) != null)
        (s['id'] as num).toInt(): '${s['nombre'] ?? ''}',
  };
  final csvVentas = csvDeExportacion(
    [
      'fecha',
      'producto',
      'cantidad',
      'monto',
      'moneda',
      'comprador',
      'vendedor'
    ],
    filasVentasMes(e.ventas, nombreProd, e.pref, e.protegidos),
  );
  final csvSuplementos = csvDeExportacion(
    ['nombre', 'categoria', 'precio_oficial', 'stock'],
    filasSuplementos(e.suplementos, e.nombreCat),
  );
  return (
    clientes: csvClientes,
    pagos: csvPagos,
    ventas: csvVentas,
    suplementos: csvSuplementos,
  );
}

/// P-GES-30 (1.48): resumen TIPADO de lo preparado, que la
/// confirmación enseña ANTES de compartir (hojas, filas,
/// excluidos contados y si la nómina va o no va).
typedef ResumenExportacionPreparada = ({
  int hojas,
  int filas,
  int excluidos,
  bool incluyeNomina,
  String texto,
});

/// A10-22·o: nombre del directorio temporal de UNA
/// exportación. Único por sello: dos exportaciones
/// solapadas ya no escriben los mismos archivos de
/// nombre fijo en la raíz temporal (se pisaban entre sí
/// y el residuo con datos personales quedaba en una
/// ruta previsible).
String nombreDirExportacion(int selloMs) =>
    'ironbody_export_$selloMs';

/// A10-22·o: barre los directorios de exportaciones
/// ANTERIORES y crea el de esta. El de la exportación en
/// curso NO se borra al volver de compartir: la app
/// receptora puede leer el URI de forma asíncrona y
/// borrar justo tras Share.shareXFiles rompería el
/// envío; queda barrido al preparar la SIGUIENTE
/// exportación, así que el residuo es como mucho una
/// exportación en un directorio no previsible. Si el
/// dueño cancela en la confirmación (nada se compartió),
/// el llamador sí borra el directorio al momento.
Future<Directory> prepararDirExportacion(
    Directory tmp, int selloMs) async {
  final propio =
      Directory('${tmp.path}/${nombreDirExportacion(selloMs)}');
  try {
    await for (final e in tmp.list()) {
      if (e is Directory &&
          e.path != propio.path &&
          e.path.split('/').last.startsWith('ironbody_export_')) {
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    }
  } catch (_) {}
  await propio.create(recursive: true);
  return propio;
}

/// Genera y comparte los CSV del mes (clientes, pagos, ventas,
/// suplementos y nómina; la nómina se omite si su cálculo falla).
/// Devuelve true si se compartió, false si hubo error.
/// P-GES-30: preparar → CONFIRMAR → compartir: si [confirmar]
/// viene, recibe el resumen de lo preparado y su «no» aborta
/// antes de compartir nada.
Future<bool> exportarExcel({
  Future<bool> Function(ResumenExportacionPreparada resumen)?
      confirmar,
}) async {
  Directory? dirExport;
  try {
    // Cliente protegido (2026-10-26, Protegido 2 H8): exportar es
    // solo del dueño, y ningún protegido viaja en los CSV.
    // 1.39 (G7-02, nº 25): la exclusión usa clienteEstaProtegido
    // (independiente del rol), NO esVistaProtegida: esta función
    // solo la llama el dueño, y para el dueño esVistaProtegida es
    // siempre false — el conjunto salía vacío y los protegidos
    // viajaban en clientes, pagos y ventas. Regla dura: los
    // protegidos NO salen en exportaciones, las haga quien las
    // haga.
    if (!AuthService().isOwner) return false;
    // --- Datos de las cuatro hojas puras ---
    final clientes = await LocalDb.instance.allMirror('clientes');
    final protegidos = <int>{};
    for (final c in clientes) {
      final id = (c['id'] as num?)?.toInt();
      if (id != null && clienteEstaProtegido(c)) protegidos.add(id);
    }
    final n = ahoraHabana();
    final pref = '${n.year.toString().padLeft(4, '0')}-'
        '${n.month.toString().padLeft(2, '0')}';
    // v1.3.4 (ítem 2): columna `fecha` indexada en vez de allMirror.
    final pagos = await LocalDb.instance.pagosDelMes(pref);
    final pagosMes =
        pagos.where((p) => '${p['fecha'] ?? ''}'.startsWith(pref)).toList();
    // Yunque R5-M3-1: los mismos filtros canónicos que
    // pagosDelPeriodo (Casa, anulados en cola, cortesías).
    final casas = await LocalDb.instance.idsCuentasCasa();
    final anuladosCola = await LocalDb.instance.pagosAnuladosEnCola();
    // 1.49 (A10-05·o): ventas SOLO de la ventana del mes
    // por la columna indexada (antes, el espejo entero
    // para filtrar el mes en Dart); el filtro fino por
    // fecha cruda sigue en filasVentasMes, dentro del
    // isolate.
    final ventas =
        await LocalDb.instance.ventasSuplementosVentanaMes(pref);
    final suplementos = await LocalDb.instance.allMirror('suplementos');
    final categorias =
        await LocalDb.instance.allMirror('categorias_suplemento');
    final nombreCat = <int, String>{
      for (final c in categorias)
        if ((c['id'] as num?) != null)
          (c['id'] as num).toInt(): '${c['nombre'] ?? ''}',
    };
    // A10-05·o: los CSV puros se generan en un isolate;
    // de vuelta solo viajan los textos ya armados.
    final csvs = await compute(
        csvBasicosExportacion,
        (
          clientes: clientes,
          pagosMes: pagosMes,
          protegidos: protegidos,
          casas: casas,
          anuladosCola: anuladosCola,
          ventas: ventas,
          suplementos: suplementos,
          nombreCat: nombreCat,
          pref: pref,
        ));
    final csvClientes = csvs.clientes;
    final csvPagos = csvs.pagos;
    final csvVentas = csvs.ventas;
    final csvSuplementos = csvs.suplementos;

    // A10-23·o: la nómina también nace como TEXTO en
    // memoria — ningún archivo se escribe todavía.
    final csvNomina = await _csvNomina(pref);
    final numHojas = 4 + (csvNomina != null ? 1 : 0);

    // P-GES-30: confirmación previa con el resumen de lo
    // PREPARADO (los protegidos excluidos van contados).
    // A10-23·o: la confirmación corre ANTES de escribir
    // ningún archivo: cancelar no deja residuo temporal
    // con datos personales y de dinero (antes los CSV ya
    // estaban escritos en disco al confirmar).
    if (confirmar != null) {
      // 20×20 T2 · S07-38: filas de DATOS de un CSV de
      // exportación: registros lógicos menos la cabecera.
      // Contar '\n' crudos contaba la cabecera como fila
      // y cada salto DENTRO de una celda entrecomillada
      // como otra; y la suma omitía la nómina, que sí se
      // exporta (numHojas ya la contaba): el resumen que
      // el dueño confirma no reconciliaba con el archivo.
      int filasDe(String csv) {
        var registros = 0;
        var enComillas = false;
        for (var i = 0; i < csv.length; i++) {
          final ch = csv[i];
          if (enComillas) {
            if (ch == '"') {
              if (i + 1 < csv.length && csv[i + 1] == '"') {
                i++; // comilla escapada: sigue dentro
              } else {
                enComillas = false;
              }
            }
          } else if (ch == '"') {
            enComillas = true;
          } else if (ch == '\n') {
            registros++;
          }
        }
        return registros > 0 ? registros - 1 : 0;
      }

      final totalFilas = filasDe(csvClientes) +
          filasDe(csvPagos) +
          filasDe(csvVentas) +
          filasDe(csvSuplementos) +
          (csvNomina == null ? 0 : filasDe(csvNomina));
      final resumen = (
        hojas: numHojas,
        filas: totalFilas,
        excluidos: protegidos.length,
        incluyeNomina: csvNomina != null,
        texto: resumenExportacion(
          hojas: numHojas,
          filas: totalFilas,
          excluidos: protegidos.length,
          incluyeNomina: csvNomina != null,
        ),
      );
      if (!await confirmar(resumen)) return false;
    }

    // Confirmado (o sin confirmación): AHORA se escribe.
    final dir = dirExport = await prepararDirExportacion(
        await getTemporaryDirectory(),
        ahoraHabana().millisecondsSinceEpoch);
    final f1 = File('${dir.path}/clientes_ironbody.csv');
    final f2 = File(
        '${dir.path}/pagos_${n.year}-${n.month.toString().padLeft(2, '0')}_ironbody.csv');
    final f3 = File(
        '${dir.path}/ventas_${n.year}-${n.month.toString().padLeft(2, '0')}_ironbody.csv');
    final f4 = File('${dir.path}/suplementos_ironbody.csv');
    final f5 = csvNomina == null
        ? null
        : File(
            '${dir.path}/nomina_${n.year}-${n.month.toString().padLeft(2, '0')}_ironbody.csv');

    await f1.writeAsString(csvClientes);
    await f2.writeAsString(csvPagos);
    await f3.writeAsString(csvVentas);
    await f4.writeAsString(csvSuplementos);
    if (f5 != null) await f5.writeAsString(csvNomina!);
    final archivos = [
      XFile(f1.path),
      XFile(f2.path),
      XFile(f3.path),
      XFile(f4.path),
      if (f5 != null) XFile(f5.path),
    ];
    // Yunque R5-M3-5: el texto anuncia solo las hojas que
    // de verdad van en el paquete; si la nómina falló, no
    // se promete en el mensaje ni se pretende que va.
    await Share.shareXFiles(archivos,
        text: 'Iron Body Gym — clientes, pagos y ventas del mes y '
            'suplementos (catálogo completo)'
            '${f5 != null ? ' y nómina del mes' : ' (la nómina no se pudo generar)'}');
    return true;
  } catch (_) {
    // A10-22·o: si algo falló antes de compartir, el
    // directorio de esta exportación no queda de residuo.
    try {
      await dirExport?.delete(recursive: true);
    } catch (_) {}
    return false;
  }
}

/// A10-11·o: la hoja de nómina del export, en su propia
/// función (era la mitad de exportarExcel). MISMA
/// composición que la pantalla de Nómina; si algo falla,
/// devuelve null y las demás hojas se comparten igual —
/// la nómina se omite en vez de tumbar todo el export.
/// A10-23·o: devuelve el TEXTO del CSV, sin escribir
/// ningún archivo: la escritura espera a la confirmación.
Future<String?> _csvNomina(String pref) async {
  try {
      final tarifa =
          await PerfilService.instance.getPagoEntrenador();
      final ventasServ =
          await LocalDb.instance.allMirror('servicio_ventas');
      final rawApk = await LocalDb.instance.getMeta('usuarios_apk');
      final usuariosApk = <Map<String, dynamic>>[];
      if (rawApk != null && rawApk.isNotEmpty) {
        for (final u in jsonDecode(rawApk) as List) {
          usuariosApk.add(Map<String, dynamic>.from(u as Map));
        }
      }
      final personas =
          <String, ({String id, int? telegramId, String nombre})>{};
      for (final u in usuariosApk) {
        final clave =
            NominaCalc.claveEntrenador('${u['username'] ?? ''}') ??
                NominaCalc.claveEntrenador('${u['nombre'] ?? ''}');
        if (clave != null) {
          personas[clave] = (
            id: '${u['id'] ?? ''}',
            telegramId: (u['telegram_id'] as num?)?.toInt() ??
                int.tryParse('${u['telegram_id'] ?? ''}'),
            nombre: (u['nombre'] as String?) ?? clave,
          );
        }
      }
      // Comisiones por dosis del mes por clave (igual que la
      // pantalla): respaldo para el entrenador sin telegram_id.
      final comisionDosis = <String, ({int dosis, double total})>{};
      final nombrePorTid =
          NominaCalc.tidsConComisionServicio(ventasServ, usuariosApk);
      for (final tid in nombrePorTid.keys) {
        final r = NominaCalc.comisionDosisDesdeVentas(
            ventasServ, tid, pref);
        if (r.total == 0 && r.dosis == 0) continue;
        final clave = NominaCalc.claveEntrenador(nombrePorTid[tid]);
        // N-3 (1.22): ACUMULAR, no sobrescribir (dos tid
        // históricos pueden caer en la misma clave).
        if (clave != null) {
          final prev = comisionDosis[clave];
          comisionDosis[clave] = prev == null
              ? r
              : (
                  dosis: prev.dosis + r.dosis,
                  total: prev.total + r.total
                );
        }
      }
      final conteoCache = <String, int>{};
      final filasNomina = <List<String>>[];
      for (final e in personas.entries) {
        if (e.value.id.isEmpty) continue;
        final eventos = await AdelantosService.instance
            .eventosDe(e.value.id, telegramId: e.value.telegramId);
        var primero = pref;
        for (final ev in eventos) {
          final mm = '${ev['mes_nomina'] ?? ''}';
          if (mm.length == 7 && mm.compareTo(primero) < 0) {
            primero = mm;
          }
        }
        final brutoPorMes = <String, double>{};
        var mes = primero;
        while (mes.compareTo(pref) <= 0) {
          conteoCache[mes] ??=
              await NominaCalc.clientesQuePagaronElMes(mes);
          brutoPorMes[mes] = conteoCache[mes]! * tarifa.toDouble();
          mes = mesSiguiente(mes);
        }
        // Autoauditoría 1.22 #1: por mes se suman TODOS los
        // tid de la clave (como el total N-3), no solo el
        // vigente (nombrePorTid está en ámbito en este sitio).
        final tidsClave =
            NominaCalc.tidsDeClave(nombrePorTid, e.key);
        final comisionesPorMes = tidsClave.isNotEmpty
            ? NominaCalc.comisionesPorMesDesdeVentasMulti(
                ventasServ, tidsClave, primero, pref)
            : (e.value.telegramId == null
                ? {pref: comisionDosis[e.key]?.total ?? 0}
                : NominaCalc.comisionesPorMesDesdeVentas(
                    ventasServ, e.value.telegramId!, primero, pref));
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
        final liquidada = await AdelantosService.instance
            .nominaLiquidada(pref, e.value.id);
        // 1.39 (G7-01, nº 21): la base del mes exportado sale
        // de SU conteo; si el mes está liquidado y su foto trae
        // base y tarifa propias, manda la foto (base ÷ tarifa
        // DE LA FOTO, como el detalle de la pantalla de Nómina)
        // — nunca el bruto dividido por la tarifa viva de hoy.
        var clientesBase = conteoCache[pref];
        if (liquidada) {
          final snap = await AdelantosService.instance.snapshotNomina(
            pref,
            entrenadorId: e.value.id,
            telegramId: e.value.telegramId,
          );
          final imp =
              AdelantosService.importesDeFotoLiquidacion(snap);
          final baseFoto = imp?.base;
          final tarifaFoto = imp?.tarifa;
          if (baseFoto != null && tarifaFoto != null && tarifaFoto > 0) {
            clientesBase = (baseFoto / tarifaFoto).round();
          }
        }
        for (final m in libro) {
          if (m.mes == pref) {
            filasNomina.add(filaNominaMes(
              e.value.nombre,
              m,
              tarifa.toDouble(),
              liquidada: liquidada,
              clientesBase: clientesBase,
            ));
          }
        }
      }
      return csvDeExportacion(
        ['entrenador', 'clientes_base', 'bruto', 'comisiones',
          'bonos', 'devengado', 'adelantos', 'deuda_entrante',
          'neto', 'a_pagar', 'liquidada'],
        filasNomina,
      );
  } catch (_) {
    return null;
  }
}
