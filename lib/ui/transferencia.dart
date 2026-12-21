/// Utilidades puras de los envíos de datos de transferencia
/// (v1.1.1): formato de fecha, agrupado del número de tarjeta
/// y agrupación del historial por mes. La pantalla que las
/// enseñaba se retiró en la 1.32 (ver la nota al final).
/// 1.37 (137-15, CAMPO-G1): la tarjeta de solo lectura
/// «Datos para transferir» vive aquí y se pinta dentro del
/// cobro por transferencia (dialogo_pago.dart).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_log.dart';
import '../caja_reglas.dart';
import '../localdb.dart';
import '../negocio.dart' show lineaMensajeAutomatico;
import 'componentes.dart';
import 'diseno.dart';

/// Fecha de un envío para la lista (PURO): '2026-10-30T21:14:00' →
/// '30/10 21:14'. Si el formato no es ISO, se devuelve tal cual.
/// 1.36 H-C3 (136-1045, GF-081): la fecha se VALIDA con
/// DateTime.tryParse antes de recortar por índices (antes
/// cualquier cadena de ≥16 caracteres se formateaba como si
/// fuera una fecha, con días/meses inventados). Lo no
/// parseable vuelve tal cual.
String textoFechaEnvio(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null || iso.length < 16) return iso;
  return '${iso.substring(8, 10)}/${iso.substring(5, 7)} '
      '${iso.substring(11, 16)}';
}

/// 1.25 T77: el número de la tarjeta agrupado de 4 en 4
/// para leerlo y dictarlo sin error («9224 1299 7203
/// 5419»). Si no son 16 dígitos, se devuelve limpio.
String numeroTarjetaAgrupado(String valor) {
  final d = valor.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.length != 16) return d.isEmpty ? valor : d;
  return [
    for (var i = 0; i < 16; i += 4) d.substring(i, i + 4),
  ].join(' ');
}

const _mesesEnvio = [
  'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
  'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
  'Diciembre',
];

/// 1.25 T77: el historial de envíos agrupado por mes
/// (reciente primero), con el conteo de cada grupo.
/// La clave sale de `enviada_ts` (ISO); sin fecha válida
/// va al grupo «Sin fecha» al final.
List<({String titulo, List<Map<String, dynamic>> envios})>
    gruposEnviosPorMes(List<Map<String, dynamic>> envios) {
  final grupos = <String, List<Map<String, dynamic>>>{};
  final orden = <String>[];
  for (final e in envios) {
    final ts = '${e['enviada_ts'] ?? ''}';
    var clave = 'sin-fecha';
    if (ts.length >= 7) {
      final mes = int.tryParse(ts.substring(5, 7));
      if (mes != null && mes >= 1 && mes <= 12) {
        // Autoauditoría 1.25 ronda 2: el mes va con
        // cero ('2026-09'), si no el orden de texto
        // pone septiembre por encima de oct-dic.
        clave = '${ts.substring(0, 4)}-'
            '${mes.toString().padLeft(2, '0')}';
      }
    }
    if (!grupos.containsKey(clave)) {
      grupos[clave] = [];
      orden.add(clave);
    }
    grupos[clave]!.add(e);
  }
  orden.sort((a, b) {
    if (a == 'sin-fecha') return 1;
    if (b == 'sin-fecha') return -1;
    return b.compareTo(a);
  });
  return [
    for (final clave in orden)
      (
        titulo: clave == 'sin-fecha'
            ? 'Sin fecha'
            : '${_mesesEnvio[int.parse(clave.split('-')[1]) - 1]} '
                '${clave.split('-')[0]}',
        envios: grupos[clave]!,
      ),
  ];
}


/// 1.32 (Oleada 2, Fase 1 — desviación 3): la pantalla
/// TransferenciaScreen se retiró: cero llamadores en
/// lib/ y test/ (grep probado al retirarla). Quedan las
/// funciones puras de arriba (textoFechaEnvio,
/// numeroTarjetaAgrupado, gruposEnviosPorMes), con sus
/// tests vivos (envios_transferencia, gestion125_t70_79).

/// 1.37 (137-15, CAMPO-G1): ¿hay datos para transferir
/// que enseñar? Hace falta al menos una tarjeta: el
/// móvil de confirmación solo no es un dato de pago, y
/// sin tarjetas la tarjeta no se pinta (nada de cajas
/// vacías en el cobro).
bool hayDatosTransferencia(String bandec, String bpa) =>
    bandec.trim().isNotEmpty || bpa.trim().isNotEmpty;

/// 1.37 (137-15, CAMPO-G1): el mensaje con los datos
/// para transferir que el staff le envía al cliente que
/// va a pagar (PURO). Las tarjetas viajan agrupadas de
/// 4 en 4, como se dictan; la que no esté configurada
/// no se menciona, y el titular y el móvil de
/// confirmación solo viajan si existen.
/// P-GES-28 (1.48): los datos que salen en un mensaje de cobro
/// se VALIDAN antes de enviar: tarjeta completa de 16 dígitos
/// y móvil de confirmación de 8 dígitos (con o sin prefijo 53).
/// Devuelve los motivos; lista vacía = datos enviables.
List<String> motivosDatosTransferenciaInvalidos({
  required String bandec,
  required String bpa,
  required String movil,
}) {
  final motivos = <String>[];
  if (bandec.trim().isNotEmpty && tarjetaValida(bandec) == null) {
    motivos.add('La tarjeta BANDEC no tiene 16 dígitos.');
  }
  if (bpa.trim().isNotEmpty && tarjetaValida(bpa) == null) {
    motivos.add('La tarjeta BPA no tiene 16 dígitos.');
  }
  if (movil.trim().isNotEmpty &&
      telefonoTransferenciaValido(movil) == null) {
    motivos.add('El móvil de confirmación no tiene 8 dígitos.');
  }
  if (bandec.trim().isEmpty && bpa.trim().isEmpty) {
    motivos.add('No hay ninguna tarjeta configurada.');
  }
  return motivos;
}

/// 1.50 A5b-25: concepto del mensaje según el PERIODO real
/// del cobro (antes el flujo enviaba siempre el defecto
/// «mensualidad», también en semanas/quincenas/personalizados).
String conceptoMensajeTransferencia(String periodo) {
  switch (periodo.trim().toLowerCase()) {
    case 'semanal':
      return 'semana';
    case 'quincenal':
      return 'quincena';
    case 'personalizado':
      return 'período personalizado';
    default:
      return 'mensualidad';
  }
}

String mensajeDatosTransferencia({
  required String bandec,
  required String bpa,
  required String movil,
  required String titular,
  required String montoTxt,
  // P-GES-28: el mensaje nombra el CONCEPTO REAL del cobro
  // (antes decía siempre «mensualidad»).
  String concepto = 'mensualidad',
}) {
  final tarjetas = <String>[
    if (bandec.trim().isNotEmpty)
      'BANDEC ${numeroTarjetaAgrupado(bandec)}',
    if (bpa.trim().isNotEmpty) 'BPA ${numeroTarjetaAgrupado(bpa)}',
  ];
  final destino = tarjetas.length == 1
      ? 'a la tarjeta ${tarjetas.single}'
      : 'a una de estas tarjetas: ${tarjetas.join(' · ')}';
  final titularTxt =
      titular.trim().isNotEmpty ? ' (titular: ${titular.trim()})' : '';
  final movilTxt = movil.trim().isNotEmpty
      ? 'Confirma tu pago al móvil ${movil.trim()}.'
      : '';
  // 1.38 (ARGON-137 B6): sin monto definido aún (p. ej.
  // el período Personalizado recién elegido, todavía sin
  // días ni monto tecleados), el mensaje no puede decir
  // «(0 CUP)»: se omite el importe y el cliente confirma
  // la cifra con el entrenador.
  final montoParte =
      montoTxt.trim().isEmpty ? '' : ' ($montoTxt CUP)';
  // 1.39 G-E-04: todo mensaje automático al cliente cierra con
  // la línea oficial (regla de Jc 2026-11-01).
  // 20×20 T3 · S05-102: el mensaje sale en LÍNEAS, no en
  // un solo párrafo — destino, confirmación e IMPORTANTE
  // se leen por separado en el WhatsApp del cliente.
  return 'Iron Body Gym: paga tu $concepto$montoParte por '
      'Transfermóvil/Enzona $destino$titularTxt.'
      '${movilTxt.isEmpty ? '' : '\n$movilTxt'}'
      '\nIMPORTANTE: activa la opción para que se vea '
      'tu número y así verificamos el pago.'
      '$lineaMensajeAutomatico';
}

/// 1.37 (137-15, CAMPO-G1): la tarjeta de SOLO LECTURA
/// «Datos para transferir». Vive DENTRO del cobro por
/// transferencia (la pinta el diálogo de pago cuando el
/// método es transferencia): es donde el entrenador la
/// necesita para darle los datos al cliente que va a
/// pagar — desde la 1.32 ninguna pantalla de su flujo
/// los enseñaba, aunque los datos sí llegaban a su
/// teléfono. Editar los datos sigue siendo del dueño,
/// en Administración → Datos bancarios. Sin tarjetas
/// configuradas no se pinta nada.
class TarjetaDatosTransferir extends StatelessWidget {
  final String bandec;
  final String bpa;
  final String movil;
  final String titular;

  /// Teléfono del cliente en forma wa.me ('53' + 8
  /// dígitos, la regla única de telefonoEfectivoWa);
  /// '' si la ficha no tiene un móvil válido: los
  /// botones avisan en vez de abrir un enlace roto.
  final String telefonoClienteWa;

  /// Monto del cobro en curso, ya formateado ('2 500').
  final String montoTxt;

  /// 1.50 A5b-25: concepto real del cobro según su periodo
  /// (ver [conceptoMensajeTransferencia]).
  final String concepto;

  /// ARGON-RESTO-B (B3): la tarjeta se pinta SIN un
  /// cliente en contexto (la puerta de la principal,
  /// CAMPO-G16): no hay a quién enviarle nada, así que
  /// los botones de envío no se pintan — antes salían
  /// habilitados y al tocarlos la tarjeta rebotaba con
  /// «El cliente no tiene un móvil válido en su ficha»,
  /// un mensaje sin sentido fuera de una ficha. Copiar
  /// los números se queda: es el uso real de la puerta.
  final bool sinCliente;

  const TarjetaDatosTransferir({
    super.key,
    required this.bandec,
    required this.bpa,
    required this.movil,
    required this.titular,
    required this.telefonoClienteWa,
    required this.montoTxt,
    this.concepto = 'mensualidad',
    this.sinCliente = false,
  });

  Future<void> _copiar(
      BuildContext context, String digitos, String etiqueta) async {
    await Clipboard.setData(ClipboardData(text: digitos));
    if (context.mounted) {
      mostrarSnack(context, '$etiqueta copiado',
          significado: SignificadoChip.exito);
    }
  }

  /// 1.44 (GES-11): guarda de vuelo del envío — la tarjeta
  /// es sin estado, así que la guarda vive en un estático
  /// de la clase: un envío en curso (o terminado hace
  /// menos de 3 s) bloquea el segundo toque, que abría
  /// WhatsApp dos veces y duplicaba la constancia.
  static DateTime? _envioEnCursoDesde;

  Future<void> _enviar(BuildContext context,
      {required bool porWhatsapp}) async {
    final desde = _envioEnCursoDesde;
    if (desde != null &&
        DateTime.now().difference(desde) < const Duration(seconds: 3)) {
      return;
    }
    _envioEnCursoDesde = DateTime.now();
    try {
      await _enviarFlujo(context, porWhatsapp: porWhatsapp);
    } catch (_) {
      // 1.50 A5b-26: la marca SOLO se limpia en error — el
      // finally de antes la anulaba siempre, matando el
      // enfriamiento de 3 s prometido y dejando pasar el
      // segundo toque tras abrir WhatsApp.
      _envioEnCursoDesde = null;
      rethrow;
    }
  }

  Future<void> _enviarFlujo(BuildContext context,
      {required bool porWhatsapp}) async {
    final wa = telefonoClienteWa.trim();
    if (wa.length != 10) {
      mostrarSnack(
          context, 'El cliente no tiene un móvil válido en su ficha',
          significado: SignificadoChip.alerta);
      return;
    }
    // 1.50 A5b-25: ANTES de enviar se validan los datos —
    // una tarjeta sin 16 dígitos o un móvil imposible NO
    // salen tal cual: se bloquea SOLO este envío, con el
    // motivo y dónde corregirlo (la validación pura ya
    // existía —motivosDatosTransferenciaInvalidos— pero
    // ningún sitio la invocaba).
    final motivos = motivosDatosTransferenciaInvalidos(
        bandec: bandec, bpa: bpa, movil: movil);
    if (motivos.isNotEmpty) {
      mostrarSnack(
          context,
          '${motivos.join(' ')} Corrige los datos en '
          'Administración → Datos bancarios.',
          significado: SignificadoChip.error);
      return;
    }
    final mensaje = mensajeDatosTransferencia(
      bandec: bandec,
      bpa: bpa,
      movil: movil,
      titular: titular,
      montoTxt: montoTxt,
      concepto: concepto,
    );
    final uri = porWhatsapp
        ? Uri.parse(
            'https://wa.me/$wa?text=${Uri.encodeComponent(mensaje)}')
        : Uri.parse(
            'sms:${wa.substring(2)}?body=${Uri.encodeComponent(mensaje)}');
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      if (context.mounted) {
        mostrarSnack(
            context,
            'No se pudo abrir ${porWhatsapp ? 'WhatsApp' : 'SMS'}',
            significado: SignificadoChip.error);
      }
      return;
    }
    // Constancia del envío, como la llevaba la pantalla
    // retirada en la 1.32: una fila por tarjeta enviada,
    // solo cuando la app externa abrió de verdad.
    final movilLocal = wa.substring(2);
    final canal = porWhatsapp ? 'WhatsApp' : 'SMS';
    // 1.50 A5b-26: cada constancia en SU try — si la de
    // Bandec fallaba, la de BPA ni se intentaba.
    if (bandec.trim().isNotEmpty) {
      try {
        await LocalDb.instance.registrarEnvioTransferencia(
            tarjeta: 'Bandec', movil: movilLocal, canal: canal);
      } catch (e) {
        AppLog.error('transferencia', 'constancia_fallo',
            d: 'Bandec: $e');
      }
    }
    if (bpa.trim().isNotEmpty) {
      try {
        await LocalDb.instance.registrarEnvioTransferencia(
            tarjeta: 'BPA', movil: movilLocal, canal: canal);
      } catch (e) {
        AppLog.error('transferencia', 'constancia_fallo',
            d: 'BPA: $e');
      }
    }
  }

  Widget _filaTarjeta(BuildContext context, String etiqueta,
      String valor,
      {required bool copiable}) {
    final digitos = valor.replaceAll(RegExp(r'[^0-9]'), '');
    return Padding(
      padding: const EdgeInsets.only(top: AppEspacio.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(etiqueta,
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSobreOscuroSuave)),
                Text(numeroTarjetaAgrupado(valor),
                    style: AppTexto.subtitulo.copyWith(
                        color: AppColores.textoSobreOscuro,
                        letterSpacing: 1.0)),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy_rounded, size: 18),
            color: AppColores.textoSobreOscuroSuave,
            // 1.48 (F2A-18): copiar NOMBRA la tarjeta
            // (BANDEC/BPA) en el tooltip y en el aviso —
            // no un genérico «Número» (032).
            tooltip: 'Copiar número de la tarjeta $etiqueta',
            // 20×20 T3 · S05-98: con la tarjeta INVÁLIDA
            // (motivos presentes), copiar queda APAGADO —
            // nada se copia desde una tarjeta no válida;
            // antes los motivos se pintaban pero no
            // llegaban a esta fila.
            onPressed: copiable
                ? () => _copiar(context, digitos, 'Tarjeta $etiqueta')
                : null,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!hayDatosTransferencia(bandec, bpa)) {
      return const SizedBox.shrink();
    }
    // 1.50 B3-12: la tarjeta se VALIDA al pintarse, no
    // recién al tocar Enviar — los datos inválidos se
    // dicen en la propia tarjeta y el envío nace apagado
    // con su motivo en la fila (también si el teléfono
    // del cliente no es válido: antes solo fallaba tras
    // tocar). El envío sigue revalidando en _enviarFlujo
    // (A5b-25) como segunda barrera.
    final motivos = motivosDatosTransferenciaInvalidos(
        bandec: bandec, bpa: bpa, movil: movil);
    final telInvalido =
        !sinCliente && telefonoClienteWa.trim().length != 10;
    final envioBloqueado = motivos.isNotEmpty || telInvalido;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: AppColores.grafitoTactico,
            borderRadius: BorderRadius.circular(AppRadio.lg),
          ),
          padding: const EdgeInsets.all(AppEspacio.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.credit_card_rounded,
                      size: 18, color: AppColores.textoSobreOscuro),
                  const SizedBox(width: AppEspacio.sm),
                  // 1.50 B3-12: el título CEDE con elipsis
                  // antes de desbordar la tarjeta a 384 dp
                  // con escalas de texto grandes (patrón
                  // ADJ-SISG-06 de la casa).
                  Flexible(
                    child: Text('Datos para transferir',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTexto.subtitulo.copyWith(
                            color: AppColores.textoSobreOscuro)),
                  ),
                ],
              ),
              if (bandec.trim().isNotEmpty)
                _filaTarjeta(context, 'BANDEC', bandec,
                    copiable: motivos.isEmpty),
              if (bpa.trim().isNotEmpty)
                _filaTarjeta(context, 'BPA', bpa,
                    copiable: motivos.isEmpty),
              if (titular.trim().isNotEmpty) ...[
                const SizedBox(height: AppEspacio.sm),
                Text('Titular: ${titular.trim()}',
                    style: AppTexto.cuerpo.copyWith(
                        color: AppColores.textoSobreOscuroSuave)),
              ],
              if (movil.trim().isNotEmpty) ...[
                const SizedBox(height: AppEspacio.xs),
                // 1.48 (F2A-18): el móvil de confirmación es
                // un DATO DE PAGO, no texto accesorio — va
                // con el mismo peso que los números de
                // tarjeta (032).
                // 20×20 T3 · S05-99: el móvil se puede
                // COPIAR como los números de tarjeta (con
                // la tarjeta válida) y ya no va apretado
                // con letterSpacing en una sola línea.
                Row(
                  children: [
                    Expanded(
                      child: Text(
                          'Móvil para confirmar: ${movil.trim()}',
                          style: AppTexto.subtitulo.copyWith(
                              color: AppColores.textoSobreOscuro)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      color: AppColores.textoSobreOscuroSuave,
                      tooltip: 'Copiar móvil de confirmación',
                      onPressed: motivos.isEmpty
                          ? () => _copiar(context,
                              movil.replaceAll(RegExp(r'[^0-9]'), ''),
                              'Móvil de confirmación')
                          : null,
                    ),
                  ],
                ),
              ],
              // 1.50 B3-12: los motivos de invalidez, en la
              // tarjeta misma (no tras tocar Enviar).
              if (motivos.isNotEmpty) ...[
                const SizedBox(height: AppEspacio.sm),
                for (final m in motivos)
                  Text(m,
                      style: AppTexto.secundario.copyWith(
                          color: AppColores.alerta)),
              ],
            ],
          ),
        ),
        // Sin cliente en contexto (sinCliente) la fila de
        // envío no existe: no hay destinatario.
        if (!sinCliente) ...[
          const SizedBox(height: AppEspacio.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.chat_rounded, size: 18),
                  // 1.48 (F2A-18): el botón nombra la ACCIÓN
                  // (enviar los datos al cliente), no solo
                  // el canal (032).
                  label: const Text('Enviar por WhatsApp'),
                  // 1.50 B3-12: con datos inválidos o sin
                  // teléfono válido del cliente, el envío
                  // nace APAGADO (su motivo va debajo).
                  onPressed: envioBloqueado
                      ? null
                      : () => _enviar(context, porWhatsapp: true),
                ),
              ),
              const SizedBox(width: AppEspacio.sm),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.sms_rounded, size: 18),
                  label: const Text('Enviar por SMS'),
                  onPressed: envioBloqueado
                      ? null
                      : () => _enviar(context, porWhatsapp: false),
                ),
              ),
            ],
          ),
          if (envioBloqueado)
            Padding(
              padding: const EdgeInsets.only(top: AppEspacio.xs),
              child: Text(
                // 20×20 T3 · S05-100: la explicación nombra
                // TODAS las causas del bloqueo, no solo la
                // primera (antes, con datos inválidos y
                // teléfono malo a la vez, solo salía una).
                [
                  if (motivos.isNotEmpty)
                    'Corrige los datos en Administración → '
                        'Datos bancarios para poder enviarlos.',
                  if (telInvalido)
                    'El cliente no tiene un móvil válido en '
                        'su ficha: no se le pueden enviar los datos.',
                ].join(' '),
                style: AppTexto.metadato.copyWith(
                    color: AppColores.alertaTexto(context)),
              ),
            ),
        ],
      ],
    );
  }
}

/// 1.38 (CAMPO-G16): la puerta permanente de la
/// principal a los datos para transferir — el acceso
/// rápido que el staff tenía hasta la 1.31 con la
/// loseta «Transferencia» de la rejilla de herramientas
/// y se perdió en la cáscara de la 1.32 (el destino no
/// se redistribuyó a ningún pilar ni a la Lupa, y la
/// pantalla quedó huérfana hasta retirarse). Espejo de
/// PuertaTodasSecciones (indice_secciones.dart): misma
/// tarjeta sobria al final del Mostrador, con el icono
/// de la loseta antigua. A diferencia del índice —que
/// es solo del dueño—, esta puerta es para TODO el
/// personal: los entrenadores son quienes la piden.
/// Quien la monta decide la visibilidad: solo con
/// tarjetas configuradas (sin datos no hay puerta).
class PuertaDatosTransferir extends StatelessWidget {
  final VoidCallback onTap;

  const PuertaDatosTransferir({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tarjeta(
      onTap: onTap,
      child: Row(
        children: [
          IconoModuloBadge.naranja(
              Icons.account_balance_rounded,
              tamanoIcono: 26),
          const SizedBox(width: AppEspacio.md),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Datos para transferir',
                    style: AppTexto.subtitulo),
                SizedBox(height: 2),
                Text(
                  'Las tarjetas y el móvil de '
                  'confirmación para cobrar por '
                  'transferencia',
                  style: AppTexto.secundario,
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
    );
  }
}
