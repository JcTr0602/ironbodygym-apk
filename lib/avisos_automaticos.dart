// Gestión 1.45 · Bandeja de Avisos WhatsApp, variante B:
// la lectura del registro de envíos AUTOMÁTICOS del día
// (`privado.registro_envios_wa` vía la RPC lectora
// `envios_automaticos_listar`, construida el 2026-12-04
// con puerta es_staff() en el servidor).
//
// La bandeja mezcla dos mundos sin confundirlos:
//  · los avisos MANUALES del día (avisosWhatsappHoy,
//    calculados en el teléfono desde el espejo), y
//  · lo que el SISTEMA ya envió solo (vencimientos de
//    las 07:00, recibos de las 21:00, regalos de
//    cumpleaños), con sus fallos visibles en la sección
//    «Falló hoy».
//
// Esta fuente NUNCA lanza: sin sesión, sin red o con la
// RPC caída devuelve null y la bandeja funciona como
// siempre (sin franja de problemas ni sección de
// fallos). El fallo del registro no puede tumbar la
// bandeja manual.
import 'package:supabase_flutter/supabase_flutter.dart';

/// Un envío automático del día, tal como lo devuelve la
/// RPC (fila de `privado.registro_envios_wa`).
class EnvioAutomatico {
  const EnvioAutomatico({
    required this.tipo,
    required this.estado,
    required this.nombre,
    this.clienteId,
    this.invitadoId,
    this.telefono,
    this.motivo,
    this.fechaEnvio,
    this.emisor,
  });

  /// vencimiento · comprobante · comprobante_plus ·
  /// regalo_cumpleanos · bienvenida (vocabulario del
  /// registro, no el de la bandeja).
  final String tipo;
  final String estado;
  final String nombre;
  final int? clienteId;
  final int? invitadoId;
  final String? telefono;
  final String? motivo;
  final DateTime? fechaEnvio;
  final String? emisor;

  bool get esProblema =>
      estado == 'fallido' ||
      estado == 'sin_whatsapp' ||
      estado == 'sin_telefono';

  /// El tipo en el vocabulario de la bandeja manual
  /// (vencido/vence_hoy/por_vencer → vencimiento;
  /// comprobante → recibo; regalo_cumpleanos → cumple).
  /// null si el tipo no tiene espejo en la bandeja
  /// (bienvenida, comprobante_plus).
  String? get tipoBandeja => switch (tipo) {
        'vencimiento' => 'vencimiento',
        'comprobante' => 'recibo',
        'regalo_cumpleanos' => 'cumple',
        _ => null,
      };

  /// Rótulo llano del tipo para la fila de «Falló hoy».
  String get rotuloTipo => switch (tipo) {
        'vencimiento' => 'Vencimiento automático',
        'comprobante' => 'Recibo automático',
        'comprobante_plus' => 'Recibo del Plus automático',
        'regalo_cumpleanos' => 'Regalo de cumpleaños automático',
        'bienvenida' => 'Bienvenida automática',
        _ => 'Aviso automático',
      };

  /// Rótulo llano del problema (el motivo del registro
  /// manda cuando viene; si no, el del estado).
  String get rotuloProblema {
    final m = (motivo ?? '').trim();
    if (m.isNotEmpty) return m;
    return switch (estado) {
      'fallido' => 'el envío falló',
      'sin_whatsapp' => 'el número no tiene WhatsApp',
      'sin_telefono' => 'sin teléfono registrado',
      _ => estado,
    };
  }
}

/// La foto del registro de envíos automáticos de hoy.
class RegistroEnviosHoy {
  RegistroEnviosHoy({
    required this.resumen,
    required this.envios,
  });

  /// Contadores del servidor: total, enviados, fallidos,
  /// sin_whatsapp, sin_telefono, saltados, sembrados.
  final Map<String, int> resumen;
  final List<EnvioAutomatico> envios;

  int get problemas =>
      (resumen['fallidos'] ?? 0) +
      (resumen['sin_whatsapp'] ?? 0) +
      (resumen['sin_telefono'] ?? 0);

  // A10-11·b: derivados calculados UNA vez (la clase corre
  // por temporizadores y la bandeja los pide por rebuild).
  late final List<EnvioAutomatico> fallosHoy =
      envios.where((e) => e.esProblema).toList();

  /// Claves «tipoBandeja:clienteId» que el sistema ya
  /// envió hoy: la bandeja las pinta como hechas («Lo
  /// envió el sistema»), no como pendientes del dueño.
  late final Set<String> clavesEnviadasSistema = {
    for (final e in envios)
      if (e.estado == 'enviado' && e.tipoBandeja != null && e.clienteId != null)
        '${e.tipoBandeja}:${e.clienteId}',
  };

  late final Map<String, DateTime?> _horaPorClave = {
    for (final e in envios)
      if (e.estado == 'enviado' && e.tipoBandeja != null && e.clienteId != null)
        '${e.tipoBandeja}:${e.clienteId}': e.fechaEnvio,
  };

  /// La hora del envío del sistema para una clave
  /// «tipoBandeja:clienteId» (para el «Enviado por el
  /// sistema · 8:56» de la fila).
  DateTime? horaEnvioSistema(String tipoBandeja, int clienteId) =>
      _horaPorClave['$tipoBandeja:$clienteId'];
}

/// Parsea la respuesta jsonb de `envios_automaticos_listar`.
/// Devuelve null si la forma no es la esperada o la RPC
/// dijo ok=false (p. ej. sin rol staff): la bandeja sigue
/// sin la parte automática.
RegistroEnviosHoy? parsearRegistroEnviosHoy(Object? respuesta) {
  if (respuesta is! Map) return null;
  final m = Map<String, dynamic>.from(respuesta);
  if (m['ok'] != true) return null;
  // A10-20·b: parseo TOLERANTE por valor — un solo campo
  // con un tipo distinto (un id como texto, un conteo como
  // texto) ya no aborta TODO el registro del día (perderlo
  // inducía reenviar avisos WhatsApp ya enviados).
  int? enteroTolerante(Object? v) =>
      v is num ? v.toInt() : int.tryParse('${v ?? ''}');
  String? textoTolerante(Object? v) =>
      v == null ? null : (v is String ? v : '$v');
  final resumen = <String, int>{};
  final r = m['resumen'];
  if (r is Map) {
    for (final e in r.entries) {
      resumen['${e.key}'] = enteroTolerante(e.value) ?? 0;
    }
  }
  final envios = <EnvioAutomatico>[];
  final lista = m['envios'];
  if (lista is List) {
    for (final f in lista) {
      if (f is! Map) continue;
      final fila = Map<String, dynamic>.from(f);
      envios.add(EnvioAutomatico(
        tipo: '${fila['tipo'] ?? ''}',
        estado: '${fila['estado'] ?? ''}',
        nombre: '${fila['nombre'] ?? 'Sin nombre'}',
        clienteId: enteroTolerante(fila['cliente_id']),
        invitadoId: enteroTolerante(fila['invitado_id']),
        telefono: textoTolerante(fila['telefono']),
        motivo: textoTolerante(fila['motivo']),
        emisor: textoTolerante(fila['emisor']),
        fechaEnvio: DateTime.tryParse('${fila['fecha_envio'] ?? ''}'),
      ));
    }
  }
  return RegistroEnviosHoy(resumen: resumen, envios: envios);
}

/// Puerto de lectura del registro (inyectable en tests).
typedef PuertoRegistroEnvios = Future<Object?> Function();

/// F1F-14 (1.48): triestado de la lectura del registro —
/// ok=true con registro (puede ser un día sin envíos) u
/// ok=false sin registro («no se pudo leer»: sin rol,
/// timeout, respuesta malformada o excepción). Antes todo
/// fallo caía en el mismo null que «sin registro» y la
/// bandeja pintaba como pendientes manuales envíos que el
/// sistema ya había hecho a las 07:00/21:00.
typedef LecturaRegistroEnvios = ({bool ok, RegistroEnviosHoy? registro});

/// La fuente de producción: la RPC por el cliente de
/// Supabase con la sesión staff vigente. Jamás lanza.
Future<LecturaRegistroEnvios> leerRegistroEnviosHoyTriestado({
  PuertoRegistroEnvios? puerto,
}) async {
  try {
    final crudo = puerto != null
        ? await puerto()
        : await Supabase.instance.client
            .rpc('envios_automaticos_listar',
                params: const {'p_solo_problemas': false})
            .timeout(const Duration(seconds: 20));
    final registro = parsearRegistroEnviosHoy(crudo);
    if (registro == null) return (ok: false, registro: null);
    return (ok: true, registro: registro);
  } catch (_) {
    return (ok: false, registro: null);
  }
}

/// Compatibilidad: la forma vieja (null ante cualquier
/// fallo). Los consumidores que distinguen el fallo usan
/// [leerRegistroEnviosHoyTriestado].
Future<RegistroEnviosHoy?> leerRegistroEnviosHoy({
  PuertoRegistroEnvios? puerto,
}) async {
  final lectura = await leerRegistroEnviosHoyTriestado(puerto: puerto);
  return lectura.ok ? lectura.registro : null;
}
