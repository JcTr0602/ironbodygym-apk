/// 1.36 (136-291…294): las TARJETAS de WhatsApp de Gestión —
/// recibo de pago, comprobante de venta y aviso como imagen
/// 4:5 con la marca, enviadas por la hoja de compartir
/// (imagen + texto): el enlace wa.me no adjunta imágenes
/// (diseño aprobado por Jc el 2026-11-17, DISENO.md de
/// tarjetas_wa). El criterio TJ-14 (revisión Hy4 adjudicada)
/// es VINCULANTE y corrige al diseño común donde choca:
///  1. Sello «PAGADO» SOLO en ventas pagadas en el acto: el
///     comprobante FIADO va sin sello, con distintivo «FIADO ·
///     Pendiente de cobro» y sin la palabra PAGADO en todo el
///     árbol (adjudicación de forma fina del carril T).
///  2. La banda de promo lleva el calificador «con tu pago
///     en el acto» dentro de la banda; fiado nunca la lleva.
///  3. El importe es bloque indivisible: miles con espacio
///     duro (U+00A0) y moneda pegada, en un solo Text sin
///     envoltura ni recorte; se ajusta el resto del lienzo.
///  4. Nombres sin recortar: etiqueta de ancho fijo y valor
///     que envuelve en 2 líneas.
///  5. Sello con rotación leve, sin sombra, colocado sobre
///     la zona del título: no pisa la caja ámbar del total
///     ni el «Pagado hasta».
///  6. En el aviso, la fecha de vencimiento es protagonista
///     (titular naranja grande), no una fila más.
///  7. Lienzo OPACO: grafito hasta el borde, sin esquinas
///     transparentes al exportar (sin radio en el lienzo).
///  8. La marca se pinta desde el asset oficial ya
///     empaquetado (assets/logo.jpg); el wordmark va en
///     texto plano «IRON BODY GYM», sin el glifo ⚡.
///  9. Fechas completas en formato único en los tres
///     documentos: «Vence el 30 de noviembre» / «Pagado
///     hasta el 30 de noviembre» (fechaLargaCorta).
/// 10. Pie con tamaño mínimo del sistema (11) y el teléfono
///     canónico junto: 58191577.
/// 136-1096 · GESTO H (1.39; aprobado por Jc en bloque el
/// 2026-11-18 — tarjetas_canva/PROPUESTAS.md §3, concepto H,
/// canva_recibo_3): SOLO en el recibo de mensualidad, el
/// sello «PAGADO» sube SOBRE la cabecera y la caja del
/// importe pasa a naranja SÓLIDA con la cifra en blanco,
/// más contundente que la caja ámbar translúcida del
/// diseño aprobado. Para el recibo sustituye a la
/// colocación de TJ-14.5; el comprobante de venta conserva
/// su sello junto al título y su caja ámbar, y la tarjeta
/// de producto conserva su caja ámbar de precio: la cita
/// cubre el recibo, no los demás documentos.
/// TJ-01 (solo motor): la captura se renderiza con su
/// escala de texto PROPIA fijada dentro de la cáscara de
/// captura (TextScaler.noScaling), no con la del teléfono —
/// el mismo principio de la imagen de nómina (136-317).
/// EXCEPCIÓN «salida-imagen» (como cierre_nomina_imagen):
/// este archivo pinta el papel fijo que se COMPARTE; sus
/// literales viven solo dentro del lienzo.
library;

import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../negocio.dart' show fechaLargaCorta, fmtMonto;
import 'componentes.dart' show mostrarSnackEnMessenger;
import 'confirmacion_cobro.dart' show conImagenTicket;
import 'diseno.dart' show AppColores;

// ── Formato del documento (PURO, testeable) ─────────────────

/// TJ-14.3: el importe de la tarjeta como bloque indivisible:
/// la cifra de fmtMonto con los miles separados por espacio
/// DURO (U+00A0) y la moneda pegada con el mismo espacio
/// duro — ni el render ni el chat pueden partirlo ni
/// recortarlo. Ej.: 4500 CUP → «4 500 CUP» (con U+00A0).
String importeTarjetaWa(num monto, String moneda) {
  final crudo = fmtMonto(monto);
  final signo = crudo.startsWith('-') ? '-' : '';
  final cuerpo = signo.isEmpty ? crudo : crudo.substring(1);
  final punto = cuerpo.indexOf('.');
  final entero = punto < 0 ? cuerpo : cuerpo.substring(0, punto);
  final decimales = punto < 0 ? '' : cuerpo.substring(punto);
  final buf = StringBuffer(signo);
  for (var i = 0; i < entero.length; i++) {
    if (i > 0 && (entero.length - i) % 3 == 0) buf.write('\u00A0');
    buf.write(entero[i]);
  }
  return '$buf$decimales\u00A0$moneda';
}

/// TJ-14.9: la fecha completa del documento, en el formato
/// único de la casa («30 de noviembre», de fechaLargaCorta).
/// ISO ilegible → '—'.
String fechaTarjetaWa(String? iso) => fechaLargaCorta(iso);

/// P-GES-64: validación de los datos OBLIGATORIOS del
/// recibo ANTES de estampar «PAGADO». Un documento que
/// certifica un pago no puede salir con el cliente vacío,
/// el importe en cero o una fecha ilegible pintada como
/// «—»: quien llama enseña estos motivos y NO ofrece la
/// tarjeta. Devuelve la lista de motivos (vacía = válido).
List<String> erroresDatosTarjetaRecibo({
  required String cliente,
  required String metodo,
  required double total,
  required String fechaIso,
  required String pagadoHastaIso,
}) {
  final errores = <String>[];
  if (cliente.trim().isEmpty) errores.add('falta el cliente');
  if (metodo.trim().isEmpty) errores.add('falta el método de pago');
  if (!total.isFinite || total <= 0) {
    errores.add('el importe no es válido');
  }
  if (fechaTarjetaWa(fechaIso) == '—') {
    errores.add('la fecha del cobro no se puede leer');
  }
  if (fechaTarjetaWa(pagadoHastaIso) == '—') {
    errores.add('el nuevo vencimiento no se puede leer');
  }
  return errores;
}

/// P-GES-64: el «pagado hasta» que dejó AQUEL cobro — no
/// el vigente del cliente, que puede ser de un cobro
/// POSTERIOR (reenviar el recibo de marzo con el
/// vencimiento de mayo certifica mal). Orden de verdad:
/// 1. Si el pago de aquel día trae su vencimiento
///    resultante en su registro, ese manda.
/// 2. Si hay pagos POSTERIORES al cobro, el vigente ya no
///    es el suyo: null (no se puede certificar).
/// 3. Si fue el último cobro, el vigente ES el que dejó.
/// [pagosCliente]: el JSON de cada pago del cliente en el
/// espejo (campos fecha / pagado_hasta*).
///
/// ACT-153 A-04: la resolución por DÍA no basta — con dos
/// pagos el mismo día, el recibo del primero certificaba
/// el vencimiento del segundo (el orden intra-día no
/// existe). Ahora: si el cobro trae su identidad
/// ([opUuidCobro], el op_uuid que la fila del feed y el
/// pago del espejo comparten), manda el pago que casa por
/// identidad; sin identidad, dos resultantes DISTINTOS el
/// mismo día son ambiguos → null (mejor no certificar que
/// certificar lo ajeno); y el resultante de un pago de
/// OTRO día ya no se hereda: sin resultante del día, solo
/// queda la vía del vigente (reglas 2-3).
String? pagadoHastaDeAquelCobro({
  required List<Map<String, dynamic>> pagosCliente,
  required String fechaCobroIso,
  required String? pagadoHastaActual,
  String? opUuidCobro,
}) {
  final diaCobro =
      fechaCobroIso.length >= 10 ? fechaCobroIso.substring(0, 10) : '';
  if (diaCobro.isEmpty) return null;
  String fechaDe(Map<String, dynamic> p) {
    final f = '${p['fecha'] ?? ''}';
    return f.length >= 10 ? f.substring(0, 10) : f;
  }

  String? resultanteDe(Map<String, dynamic> p) {
    for (final clave in const [
      'pagado_hasta',
      'nuevo_pagado_hasta',
      'pagado_hasta_resultante',
    ]) {
      final v = '${p[clave] ?? ''}'.trim();
      if (v.length >= 10) return v.substring(0, 10);
    }
    return null;
  }

  String? vigenteSiUltimo(bool hayPosteriores) {
    if (hayPosteriores) return null;
    final actual = (pagadoHastaActual ?? '').trim();
    return actual.length >= 10 ? actual.substring(0, 10) : null;
  }

  var hayPosteriores = false;
  final delDia = <Map<String, dynamic>>[];
  for (final p in pagosCliente) {
    final f = fechaDe(p);
    if (f.isEmpty) continue;
    if (f.compareTo(diaCobro) > 0) {
      hayPosteriores = true;
    } else if (f == diaCobro) {
      delDia.add(p);
    }
  }
  // 1 (A-04): la identidad del pago manda sobre el día.
  final uuid = (opUuidCobro ?? '').trim();
  if (uuid.isNotEmpty) {
    for (final p in delDia) {
      if ('${p['op_uuid'] ?? ''}' == uuid) {
        return resultanteDe(p) ?? vigenteSiUltimo(hayPosteriores);
      }
    }
  }
  // 2 (A-04): los resultantes DEL DÍA — uno solo (o varios
  // con el mismo valor) certifican; dos distintos sin
  // identidad que los desambigüe, ninguno.
  final resultantesDia = <String>{};
  for (final p in delDia) {
    final r = resultanteDe(p);
    if (r != null) resultantesDia.add(r);
  }
  if (resultantesDia.length == 1) return resultantesDia.first;
  if (resultantesDia.length > 1) return null;
  // 3: sin resultante del día, la vía del vigente.
  return vigenteSiUltimo(hayPosteriores);
}

// ── Lienzo común ────────────────────────────────────────────

const double _anchoTarjetaWa = 360;
const double _altoTarjetaWa = 450; // 4:5

const _fondoWa = AppColores.grafitoTactico;
const _naranjaWa = AppColores.naranja;
const _textoSuaveWa = Color(0xFFB9C0CC);
const _verdeWa = Color(0xFF2FBF71);
const _ambarCajaWa = Color(0xFF3A2C17);

/// La cáscara del lienzo: tamaño fijo 4:5, grafito OPACO
/// hasta el borde (TJ-14.7), banda naranja superior,
/// cabecera con el logo oficial (TJ-14.8) y escala de
/// texto propia fijada (TJ-01).
class _LienzoTarjetaWa extends StatelessWidget {
  const _LienzoTarjetaWa({
    required this.tipo,
    required this.hijos,
    this.pieAutomatico = false,
    this.selloCabecera,
  });

  /// El tipo del documento en naranja y versalitas.
  final String tipo;
  final List<Widget> hijos;

  /// true en el aviso (pie = línea automática estándar);
  /// false en recibo/comprobante (pie = gracias + contacto).
  final bool pieAutomatico;

  /// 136-1096 (GESTO H): el sello que se estampa SOBRE la
  /// cabecera (la fila del logo y el wordmark), solapándola
  /// como un cuño. Solo lo pasa el recibo de mensualidad;
  /// el resto de documentos va sin él (null).
  final Widget? selloCabecera;

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.noScaling),
      child: Container(
        width: _anchoTarjetaWa,
        // 4:5 de referencia: alto MÍNIMO 450; si el contenido
        // lo exige (nombres largos que envuelven, promo), el
        // lienzo crece en vez de recortar (TJ-14.3/4).
        constraints: const BoxConstraints(minHeight: _altoTarjetaWa),
        color: _fondoWa,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(height: 8, color: _naranjaWa),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Row(
                    children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'assets/logo.jpg',
                      width: 52,
                      height: 52,
                      fit: BoxFit.cover,
                      cacheWidth: 156,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'IRON BODY GYM',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'TRINIDAD · CUBA',
                          style: TextStyle(
                            color: _textoSuaveWa,
                            fontSize: 11,
                            letterSpacing: 2.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                    ],
                  ),
                  // 136-1096: el cuño va SOBRE la cabecera,
                  // a su derecha, solapando el wordmark —
                  // como en el molde de Canva (recibo_3).
                  if (selloCabecera != null)
                    Positioned(
                      right: 0,
                      top: 8,
                      child: selloCabecera!,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
              child: Text(
                tipo.toUpperCase(),
                style: const TextStyle(
                  color: _naranjaWa,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.6,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: hijos,
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24),
              child: Divider(color: Color(0xFF333B47), height: 1),
            ),
            // El pie sale de DOS constructores cerrados
            // (automático / gracias+contacto): no hay pie
            // libre ni configurable por llamador.
            // Titular de decisión nº 26 (el teléfono del pie
            // de las tarjetas): SIN DECIDIR — el 58191577 se
            // conserva tal cual; no se toca aquí.
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 14),
              child: pieAutomatico
                  ? const Text(
                      '🤖 Mensaje automático de nuestro sistema de '
                      'gestión; no lo envía una persona. Si vas a '
                      'responder, escríbenos al 58191577.',
                      style: TextStyle(
                          color: _textoSuaveWa, fontSize: 11),
                    )
                  : const Text(
                      '💪 Gracias por entrenar con nosotros. Si vas '
                      'a responder, escríbenos al 58191577.',
                      style: TextStyle(
                          color: _textoSuaveWa, fontSize: 11),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// TJ-14.4: fila etiqueta/valor del documento — etiqueta de
/// ancho fijo; el valor envuelve en hasta 2 líneas, jamás
/// se recorta con puntos suspensivos.
class _FilaTarjetaWa extends StatelessWidget {
  const _FilaTarjetaWa(this.etiqueta, this.valor);

  final String etiqueta;
  final String valor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              etiqueta,
              style: const TextStyle(color: _textoSuaveWa, fontSize: 14),
            ),
          ),
          Expanded(
            child: Text(
              valor,
              maxLines: 2,
              softWrap: true,
              overflow: TextOverflow.visible,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// TJ-14.3/5: la caja ámbar del importe protagonista. El
/// importe va en UN solo Text sin envoltura (softWrap
/// false, overflow visible): es bloque indivisible.
/// 136-1096 (GESTO H): con [solida] la caja pasa a naranja
/// SÓLIDA con la cifra en blanco — solo el recibo de
/// mensualidad la pide; comprobante y producto quedan
/// con la caja ámbar del diseño aprobado.
class _CajaImporteWa extends StatelessWidget {
  const _CajaImporteWa({
    required this.etiqueta,
    required this.importe,
    this.solida = false,
  });

  final String etiqueta;
  final String importe;

  /// true = caja naranja sólida, cifra en blanco (recibo).
  final bool solida;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('caja_importe_tarjeta_wa'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: solida ? _naranjaWa : _ambarCajaWa,
        borderRadius: BorderRadius.circular(14),
        border: solida
            ? null
            : Border.all(color: _naranjaWa.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Text(
            etiqueta,
            style: TextStyle(
              color: solida ? Colors.white : _textoSuaveWa,
              fontSize: 14,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            // F2G-35: el importe ENCAJA en su caja
            // (FittedBox dentro del Expanded) — con
            // softWrap:false + overflow visible un importe
            // largo se salía del lienzo.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                importe,
                key: const ValueKey('importe_tarjeta_wa'),
                softWrap: false,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: solida ? Colors.white : _naranjaWa,
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// TJ-14.5: el sello «PAGADO» — rotación leve, sin sombra.
/// Su colocación la decide quien lo usa: en el recibo va
/// SOBRE la cabecera (136-1096, GESTO H, vía
/// _LienzoTarjetaWa.selloCabecera); en el comprobante va
/// junto al título, lejos de la caja del importe y del
/// «Pagado hasta».
class _SelloTarjetaWa extends StatelessWidget {
  const _SelloTarjetaWa({required this.texto, required this.color});

  final String texto;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: -0.09,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 2.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          texto,
          style: TextStyle(
            color: color,
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
          ),
        ),
      ),
    );
  }
}

class _SelloPagadoWa extends StatelessWidget {
  const _SelloPagadoWa();

  @override
  Widget build(BuildContext context) {
    return const _SelloTarjetaWa(texto: 'PAGADO', color: _verdeWa);
  }
}

/// El distintivo del comprobante FIADO (adjudicación de
/// forma fina de TJ-14.1): ámbar, visible, sin la palabra
/// prohibida — la venta no está pagada y el documento lo
/// dice tal cual.
class _DistintivoFiadoWa extends StatelessWidget {
  const _DistintivoFiadoWa();

  @override
  Widget build(BuildContext context) {
    return const _SelloTarjetaWa(
        texto: 'FIADO', color: Color(0xFFFBBF24));
  }
}

/// Título del documento con el sello/distintivo a su
/// derecha, en la misma banda (TJ-14.5: el sello vive
/// aquí, nunca sobre la caja del importe).
class _TituloConSelloWa extends StatelessWidget {
  const _TituloConSelloWa({required this.titulo, this.sello});

  final String titulo;
  final Widget? sello;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            titulo,
            maxLines: 2,
            softWrap: true,
            overflow: TextOverflow.visible,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 27,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (sello != null) ...[
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: sello!,
          ),
        ],
      ],
    );
  }
}

// ── 136-292 · Recibo de pago ────────────────────────────────

class TarjetaWaRecibo extends StatelessWidget {
  const TarjetaWaRecibo({
    super.key,
    required this.cliente,
    required this.concepto,
    required this.metodo,
    required this.fechaIso,
    required this.total,
    this.moneda = 'CUP',
    required this.pagadoHastaIso,
  });

  final String cliente;

  /// El concepto/período del título («Mensualidad»).
  final String concepto;
  final String metodo;

  /// Fecha del cobro, ISO (yyyy-MM-dd…).
  final String fechaIso;
  final double total;
  final String moneda;

  /// El nuevo vencimiento, ISO.
  final String pagadoHastaIso;

  @override
  Widget build(BuildContext context) {
    return _LienzoTarjetaWa(
      tipo: 'Recibo de pago',
      // 136-1096 (GESTO H): el sello ya no va junto al
      // título — se estampa SOBRE la cabecera del recibo.
      // El recibo solo se emite de un cobro ya registrado
      // (confirmación del cobro o reenvío de un cobro de
      // Actividad), así que el «PAGADO» es siempre verdad
      // en este documento: no existe variante pendiente.
      selloCabecera: const _SelloPagadoWa(),
      hijos: [
        // Yunque 1.36 (C7-01): el título ES el concepto
        // del cobro — antes titulaba siempre «Mensualidad»
        // y un cobro semanal se contradecía dentro de la
        // misma tarjeta («Concepto: Semanal» debajo). La
        // fila de concepto sale: el título ya lo dice.
        _TituloConSelloWa(
          titulo: concepto.isNotEmpty ? concepto : 'Mensualidad',
        ),
        const SizedBox(height: 10),
        _FilaTarjetaWa('Cliente', cliente),
        _FilaTarjetaWa('Método', metodo),
        _FilaTarjetaWa('Fecha', fechaTarjetaWa(fechaIso)),
        // 136-1096 (GESTO H): caja naranja sólida, cifra
        // en blanco.
        _CajaImporteWa(
          etiqueta: 'Total pagado',
          importe: importeTarjetaWa(total, moneda),
          solida: true,
        ),
        // Titular de decisión nº 25 (DECIDIDO 2026-12-09,
        // P-GES-64): la fila «También pagó» en otra moneda
        // SALE del recibo — manda la regla de Jc «efectivo
        // O transferencia, nunca mixto»: un cobro es de una
        // moneda y el recibo certifica esa, no dos.
        const SizedBox(height: 8),
        _FilaTarjetaWa(
          'Pagado hasta',
          fechaTarjetaWa(pagadoHastaIso),
          // F2G-35: la fecha va en blanco — el verde es la
          // señal del dinero y una fecha no es un importe.
        ),
      ],
    );
  }
}

// ── 136-293 · Comprobante de venta ──────────────────────────

class TarjetaWaComprobante extends StatelessWidget {
  const TarjetaWaComprobante({
    super.key,
    required this.cliente,
    required this.titulo,
    required this.producto,
    required this.cantidad,
    required this.fechaIso,
    required this.total,
    this.moneda = 'CUP',
    required this.esFiado,
    required this.conPromo,
  });

  final String cliente;

  /// «Suplemento» / «Servicio» — el título del documento.
  final String titulo;
  final String producto;
  final int cantidad;
  final String fechaIso;
  final double total;
  final String moneda;

  /// TJ-14.1: fiado ⇒ sin sello, sin promo, con distintivo.
  final bool esFiado;

  /// La promo SOLO nace de ventas pagadas en el acto: el
  /// llamador la calcula con la regla de la casa
  /// (conPromoVentaSuplemento ya excluye el fiado); aquí se
  /// vuelve a guardar la verdad: fiado nunca la pinta.
  final bool conPromo;

  bool get _promoVisible => conPromo && !esFiado;

  @override
  Widget build(BuildContext context) {
    return _LienzoTarjetaWa(
      tipo: 'Comprobante de venta',
      hijos: [
        _TituloConSelloWa(
          titulo: titulo,
          sello: esFiado ? const _DistintivoFiadoWa() : const _SelloPagadoWa(),
        ),
        if (esFiado)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Pendiente de cobro',
              style: TextStyle(
                color: Color(0xFFFBBF24),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        const SizedBox(height: 10),
        _FilaTarjetaWa('Cliente', cliente),
        _FilaTarjetaWa('Producto', producto),
        _FilaTarjetaWa('Cantidad', '$cantidad'),
        _FilaTarjetaWa('Fecha', fechaTarjetaWa(fechaIso)),
        _CajaImporteWa(
          etiqueta: esFiado ? 'Total' : 'Total pagado',
          importe: importeTarjetaWa(total, moneda),
        ),
        if (_promoVisible) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF14352A),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _verdeWa.withValues(alpha: 0.6)),
            ),
            child: const Text(
              '🎁 Tu compra incluye 1 mes de gym gratis con tu '
              'pago en el acto. ¡Aprovéchalo!',
              style: TextStyle(
                color: Color(0xFFB9F5D5),
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// DES-TI-03 (aprobada por Jc 2026-11-21): la tarjeta
/// PÓSTER del suplemento. Compartir un producto ya no
/// adjunta la foto cruda con texto plano: sale el lienzo
/// de la casa (logo, foto, nombre, presentación y precio)
/// como imagen, con el texto de siempre de acompañamiento
/// (regla de Jc: la tarjeta compartida se lee como póster,
/// no como captura ni como foto suelta). Sin stock: el
/// cliente no necesita verlo (criterio F4-13/T120).
class TarjetaWaProducto extends StatelessWidget {
  const TarjetaWaProducto({
    super.key,
    required this.nombre,
    required this.presentacion,
    required this.precio,
    this.moneda = 'CUP',
    this.equivalenteCup,
    this.foto,
  });

  final String nombre;

  /// La descripción del suplemento, si la tiene.
  final String presentacion;

  /// 1.39 (G-A-37): null = el producto no tiene precio
  /// visible: el póster sale SIN la caja de precio, nunca
  /// con un «0» inventado.
  final double? precio;
  final String moneda;

  /// «≈ 12.500 CUP» cuando el precio está en USD y hay
  /// tasa: el mismo equivalente que dice el texto.
  final String? equivalenteCup;

  /// La foto del producto (local o de la caché); sin foto
  /// la tarjeta sale con su panel de marca.
  final File? foto;

  @override
  Widget build(BuildContext context) {
    return _LienzoTarjetaWa(
      tipo: 'Suplemento',
      pieAutomatico: true,
      hijos: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: foto != null
              ? Image.file(
                  foto!,
                  width: double.infinity,
                  height: 190,
                  fit: BoxFit.cover,
                  cacheWidth: 1080,
                  // ARGON-RESTO-C (C7): si el archivo no
                  // decodifica (o desapareció), la tarjeta
                  // cae al MISMO panel de marca que pinta
                  // sin foto — sin errorBuilder, Image.file
                  // dejaba el hueco vacío del lienzo (la
                  // tarjeta hermana de regalo ya lo traía).
                  errorBuilder: (_, __, ___) => Container(
                    width: double.infinity,
                    height: 190,
                    color: Colors.white.withValues(alpha: 0.06),
                    child: const Icon(Icons.inventory_2_rounded,
                        size: 64, color: _textoSuaveWa),
                  ),
                )
              : Container(
                  width: double.infinity,
                  height: 190,
                  color: Colors.white.withValues(alpha: 0.06),
                  child: const Icon(Icons.inventory_2_rounded,
                      size: 64, color: _textoSuaveWa),
                ),
        ),
        const SizedBox(height: 14),
        Text(
          nombre,
          // H-13a (Argón 1.38): el lienzo del póster es
          // fijo; sin tope, un nombre largo desbordaba.
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
        if (presentacion.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            presentacion.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style:
                const TextStyle(color: _textoSuaveWa, fontSize: 13),
          ),
        ],
        // 1.39 (G-A-37): sin precio visible, sin caja.
        if (precio != null)
          _CajaImporteWa(
            etiqueta: 'Precio',
            importe: importeTarjetaWa(precio!, moneda),
          ),
        if (equivalenteCup != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              equivalenteCup!,
              style:
                  const TextStyle(color: _textoSuaveWa, fontSize: 13),
            ),
          ),
      ],
    );
  }
}

// ── 136-294 · Aviso ─────────────────────────────────────────

class TarjetaWaAviso extends StatelessWidget {
  const TarjetaWaAviso({
    super.key,
    required this.nombre,
    required this.vencimientoIso,
    this.precios = const [],
    this.yaVencido = false,
  });

  /// El nombre completo del cliente (el saludo usa el
  /// primer nombre, como los textos de la casa).
  final String nombre;

  /// La fecha de vencimiento, ISO — la protagonista.
  final String vencimientoIso;

  /// Precios vigentes ya formateados («2 000 CUP en
  /// efectivo»); vacío = sin bloque de precios.
  final List<String> precios;
  final bool yaVencido;

  @override
  Widget build(BuildContext context) {
    final primerNombre = nombre.trim().split(' ').first;
    return _LienzoTarjetaWa(
      tipo: 'Aviso importante',
      pieAutomatico: true,
      hijos: [
        Text(
          yaVencido
              ? 'Tu mensualidad\nestá vencida'
              : 'Tu mensualidad\nvence pronto',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 27,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Hola, $primerNombre 👋',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        const SizedBox(height: 10),
        // TJ-14.6: la fecha de vencimiento manda en el
        // aviso — titular naranja grande, formato único.
        Text(
          yaVencido
              ? 'Venció el ${fechaTarjetaWa(vencimientoIso)}'
              : 'Vence el ${fechaTarjetaWa(vencimientoIso)}',
          key: const ValueKey('fecha_aviso_tarjeta_wa'),
          style: const TextStyle(
            color: _naranjaWa,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Renueva a tiempo para no perder tu ritmo de '
          'entrenamiento ni tu puesto en el horario.',
          style: TextStyle(color: Colors.white, fontSize: 15),
        ),
        if (precios.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Divider(color: Color(0xFF333B47), height: 1),
          const SizedBox(height: 8),
          _FilaTarjetaWa('Mensualidad', precios.first),
          for (final p in precios.skip(1))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                p,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

// ── 1.38 CAMPO-G17 · Tarjeta del regalo de cumpleaños ──────

/// CAMPO-G17 (reporte de Jc, 2026-11-21): la felicitación
/// del regalo de cumpleaños salía SOLO como texto por wa.me
/// («no aparece ninguna foto para acompañar la
/// felicitación») — el enlace wa.me no adjunta imágenes y
/// el flujo nunca tuvo tarjeta. Esta es la tarjeta PÓSTER
/// del regalo, sobre el lienzo de la casa: la foto
/// ESTABLECIDA del cliente cuando la tiene (si no, el logo
/// en su panel de marca), el saludo con su nombre, el mes
/// regalado y el nuevo vencimiento protagonista (TJ-14.6).
/// Las fechas llegan YA en fecha larga de la casa
/// («21 de diciembre»): las formatea la ficha con su
/// _fmtFechaLarga, la misma que enseña el mensaje de texto.
/// Quien llama resuelve la foto con precarga y tope ANTES
/// de pintar (lección C16 de Clientes: capturar sin esperar
/// la foto la deja vacía); si la foto falla, [foto] va null
/// y la tarjeta sale con el logo — nunca con un hueco.
class TarjetaWaRegaloCumple extends StatelessWidget {
  const TarjetaWaRegaloCumple({
    super.key,
    required this.nombre,
    required this.hastaFmt,
    this.anteriorFmt,
    this.foto,
  });

  /// El nombre completo del cliente (TJ-14.4: envuelve en
  /// 2 líneas, jamás se recorta).
  final String nombre;

  /// El nuevo vencimiento en fecha larga («21 de diciembre»).
  final String hastaFmt;

  /// El vencimiento anterior en fecha larga, si lo había.
  final String? anteriorFmt;

  /// La foto establecida del cliente; null = panel con el
  /// logo de la casa.
  final File? foto;

  @override
  Widget build(BuildContext context) {
    return _LienzoTarjetaWa(
      // F2G-35: el saludo se dice una vez (el titular); el
      // tipo del lienzo nombra el documento.
      tipo: 'Mensualidad de regalo',
      hijos: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: foto != null
              ? Image.file(
                  foto!,
                  width: double.infinity,
                  height: 200,
                  fit: BoxFit.cover,
                  cacheWidth: 1080,
                  // Si el archivo se movió o no decodifica,
                  // la tarjeta cae al panel del logo: nunca
                  // un hueco ni un icono de error.
                  errorBuilder: (_, __, ___) =>
                      const _PanelLogoRegalo(),
                )
              : const _PanelLogoRegalo(),
        ),
        const SizedBox(height: 14),
        // ARGON-RESTO-B (B9): el saludo va en DOS
        // renglones — «¡Feliz cumpleaños!» y el nombre
        // solo en el suyo. En un solo Text con maxLines 2,
        // un nombre cubano típico (nombre + dos apellidos,
        // ~24 caracteres tras un prefijo fijo de 19)
        // necesitaba 3 líneas y la tercera se PERDÍA en
        // silencio: el póster salía sin el apellido. El
        // nombre conserva su renglón propio con hasta 3
        // líneas (TJ-14.4: envuelve, jamás se recorta).
        const Text(
          '¡Feliz cumpleaños!',
          style: TextStyle(
            color: Colors.white,
            fontSize: 27,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
        Text(
          nombre,
          maxLines: 3,
          softWrap: true,
          overflow: TextOverflow.visible,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 27,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Te hemos regalado 1 mensualidad por tu día 🎂',
          style: TextStyle(color: Colors.white, fontSize: 15),
        ),
        if (anteriorFmt != null) ...[
          const SizedBox(height: 10),
          _FilaTarjetaWa('Vencía el', anteriorFmt!),
        ],
        const SizedBox(height: 8),
        // El nuevo vencimiento manda en el documento, como
        // la fecha del aviso (TJ-14.6): titular naranja.
        Text(
          anteriorFmt != null
              ? 'Nuevo vencimiento: $hastaFmt'
              : 'Válida hasta el $hastaFmt',
          key: const ValueKey('vencimiento_tarjeta_regalo'),
          style: const TextStyle(
            color: _naranjaWa,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '¡A seguir dándole duro! 💪🔥',
          style: TextStyle(color: Colors.white, fontSize: 15),
        ),
      ],
    );
  }
}

/// El panel de marca cuando el cliente no tiene foto (o la
/// suya no se pudo cargar): el logo oficial centrado sobre
/// el panel suave del lienzo, a la misma altura que la foto
/// para que el póster no cambie de proporciones.
class _PanelLogoRegalo extends StatelessWidget {
  const _PanelLogoRegalo();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 200,
      color: Colors.white.withValues(alpha: 0.06),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Image.asset(
            'assets/logo.jpg',
            width: 120,
            height: 120,
            fit: BoxFit.cover,
            cacheWidth: 360,
          ),
        ),
      ),
    );
  }
}

// ── 136-291 · Motor: captura PNG + hoja de compartir ────────

/// Muestra la tarjeta en un diálogo (la misma gramática de
/// la foto de nómina: vista + «Compartir imagen») y la
/// comparte como PNG con [texto] de pie por la hoja del
/// sistema. La captura usa la cáscara propia de la tarjeta
/// (escala fijada en el lienzo, TJ-01) a pixelRatio 3.0
/// sobre el lienzo de 360×450 → PNG de 1080×1350.
///
/// ARGON-RESTO-B (B10): devuelve TRUE solo si el usuario
/// tocó «Compartir imagen» y la hoja del sistema aceptó
/// la imagen; cerrar la previa sin compartir devuelve
/// false. Quien llama decide con eso si tiene sentido
/// pedir la confirmación de envío (antes se pedía
/// siempre, afirmando «se compartió desde la hoja del
/// sistema» aunque no se hubiera compartido nada). Los
/// llamadores que no necesitan el dato pueden seguir
/// esperándola como un Future<void> cualquiera.
/// P-GES-64: captura DESACOPLADA del diálogo — la tarjeta
/// se monta fuera de pantalla (overlay, a la izquierda de
/// la ventana) a sus 360 dp REALES y se captura ahí: la
/// imagen ya no depende del ancho del diálogo ni del
/// teléfono (en un teléfono estrecho el diálogo recortaba
/// el lienzo y la captura salía a otro tamaño).
Future<ui.Image?> _capturarTarjeta360(
    BuildContext context, Widget tarjeta) async {
  final key = GlobalKey();
  final overlay = Overlay.of(context);
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -10000,
      top: 0,
      child: Material(
        type: MaterialType.transparency,
        child: RepaintBoundary(key: key, child: tarjeta),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final obj = key.currentContext?.findRenderObject();
    if (obj is! RenderRepaintBoundary) return null;
    return await obj.toImage(pixelRatio: 3.0);
  } finally {
    entry.remove();
  }
}

Future<bool> mostrarCompartirTarjetaWa(
  BuildContext context, {
  required Widget tarjeta,
  required String texto,
  required String nombreArchivo,
}) async {
  var compartiendo = false;
  var compartio = false;
  final messenger = ScaffoldMessenger.of(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
      content: SingleChildScrollView(child: tarjeta),
      actions: [
        TextButton(
          // F2G-35: «Cerrar» se bloquea mientras se comparte.
          onPressed:
              compartiendo ? null : () => Navigator.of(ctx).pop(),
          child: const Text('Cerrar'),
        ),
        FilledButton.icon(
            icon: compartiendo
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.share_rounded, size: 18),
            label: Text(
                compartiendo ? 'Compartiendo…' : 'Compartir imagen'),
            onPressed: compartiendo
                ? null
                : () async {
                    setLocal(() => compartiendo = true);
                    try {
                      // P-GES-64: la captura sale de la
                      // copia fuera de pantalla a 360 dp,
                      // no del diálogo.
                      final imagen =
                          await _capturarTarjeta360(ctx, tarjeta);
                      if (imagen == null) {
                        throw StateError('sin captura de la tarjeta');
                      }
                      await conImagenTicket(imagen, (bytes) async {
                        final dir = await getTemporaryDirectory();
                        final f = await File('${dir.path}/$nombreArchivo.png')
                            .writeAsBytes(bytes);
                        final resultado = await Share.shareXFiles(
                            [XFile(f.path)],
                            text: texto);
                        // P-GES-64: «compartido» solo si la
                        // hoja del sistema CONFIRMA el envío
                        // (ShareResultStatus.success): cerrar
                        // la hoja sin compartir ya no cuenta
                        // como compartido.
                        compartio =
                            resultado.status == ShareResultStatus.success;
                        // F2G-35: confirmación al volver de la
                        // hoja del sistema.
                        if (compartio) {
                          mostrarSnackEnMessenger(
                              messenger, 'Imagen compartida');
                        }
                      });
                    } catch (_) {
                      mostrarSnackEnMessenger(
                          messenger, 'No se pudo compartir la imagen');
                    } finally {
                      setLocal(() => compartiendo = false);
                    }
                  },
        ),
      ],
      ),
    ),
  );
  return compartio;
}

/// Solo para tests del motor: expone el tamaño del lienzo.
@visibleForTesting
Size get tamanoLienzoTarjetaWa =>
    const Size(_anchoTarjetaWa, _altoTarjetaWa);
