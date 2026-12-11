/// 1.30 (§14 · Marcas verificadas): las marcas personales
/// que el cliente registra en su app de Clientes, con el
/// sello de verificación del personal.
///
/// Dónde viven: en Supabase, tabla `public.sync_marcas`
/// (las crea la app de Clientes por las RPC
/// `registrar_marca_cliente` / `actualizar_marca_cliente`);
/// NO viven en el espejo local de Gestión ni viajan por
/// sync_ops: se leen y se verifican en línea por las RPC
/// `admin_marcas_cliente` / `admin_verificar_marca`, con
/// guarda de personal en el servidor (`es_staff()`: dueño
/// y entrenadores). El estado de verificación son las
/// columnas `verificada_*` de la misma fila: toda marca
/// nace «Sin verificar» y editarla en la app le retira el
/// aval (el aval era sobre el valor anterior).
///
/// Sin caché a propósito: la lista es pequeña (tope 200
/// en el servidor) y la pantalla se abre a demanda desde
/// la ficha; la honestidad manda — sin conexión se dice y
/// no se inventa una copia vieja (error ≠ vacío).
library;

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_log.dart';

/// Una marca personal tal como la devuelve el servidor,
/// con su estado de verificación.
class MarcaServidor {
  final int id;
  final int ejercicioId;
  final String? ejercicioNombre;
  final double peso;
  final String fecha; // 'aaaa-mm-dd'
  final bool verificada;
  final String? verificadaPor;
  final String? verificadaRol; // 'dueno' | 'entrenador'
  final DateTime? verificadaEn;

  const MarcaServidor({
    required this.id,
    required this.ejercicioId,
    required this.ejercicioNombre,
    required this.peso,
    required this.fecha,
    required this.verificada,
    required this.verificadaPor,
    required this.verificadaRol,
    required this.verificadaEn,
  });

  factory MarcaServidor.desdeRpc(Map<String, dynamic> f) {
    return MarcaServidor(
      id: (f['id'] as num?)?.toInt() ?? 0,
      ejercicioId: (f['ejercicio_id'] as num?)?.toInt() ?? 0,
      ejercicioNombre: f['ejercicio_nombre'] as String?,
      peso: (f['peso'] as num?)?.toDouble() ?? 0,
      fecha: '${f['fecha'] ?? ''}',
      verificada: f['verificada'] == true,
      verificadaPor: f['verificada_por'] as String?,
      verificadaRol: f['verificada_rol'] as String?,
      verificadaEn: DateTime.tryParse('${f['verificada_en'] ?? ''}'),
    );
  }
}

/// El sello de estado de una marca, tal como se lee en la
/// ficha (y como la app de Clientes lo pintará en la 0.5
/// con estas mismas palabras): «Sin verificar» ·
/// «Verificada por el dueño» · «Verificada por <nombre>».
String textoSelloMarca(MarcaServidor m) {
  if (!m.verificada) return 'Sin verificar';
  if (m.verificadaRol == 'dueno') return 'Verificada por el dueño';
  final nombre = (m.verificadaPor ?? '').trim();
  return nombre.isEmpty
      ? 'Verificada por un entrenador'
      : 'Verificada por $nombre';
}

/// El peso de una marca en kg, con la coma decimal de la
/// casa y sin decimales cuando es entero («100 kg»,
/// «102,5 kg»).
String fmtPesoKg(double peso) {
  if (peso == peso.roundToDouble()) return '${peso.toInt()} kg';
  return '${peso.toStringAsFixed(1).replaceAll('.', ',')} kg';
}

/// Lee y verifica las marcas de un cliente contra el
/// servidor. [rpcParaTest] es la costura de los tests (el
/// patrón de `ActividadClienteService`): recibe el nombre
/// de la RPC y sus parámetros y devuelve la respuesta
/// cruda. Toda llamada lleva el timeout de escritura de
/// la casa (12 s) y toda respuesta malformada es un error,
/// nunca una lista vacía inventada.
class MarcasClienteService {
  final Future<Object?> Function(
      String rpc, Map<String, dynamic> params)? _rpcParaTest;

  MarcasClienteService({
    Future<Object?> Function(String rpc, Map<String, dynamic> params)?
        rpcParaTest,
  }) : _rpcParaTest = rpcParaTest;

  Future<Object?> _rpc(String nombre, Map<String, dynamic> params) async {
    final paraTest = _rpcParaTest;
    if (paraTest != null) return paraTest(nombre, params);
    return Supabase.instance.client
        .rpc(nombre, params: params)
        .timeout(const Duration(seconds: 12));
  }

  /// Las marcas del cliente [clienteId], de la más
  /// reciente a la más antigua (el orden lo fija el
  /// servidor: fecha DESC, id DESC; tope 200).
  Future<List<MarcaServidor>> consultar(int clienteId) async {
    final res = await _rpc('admin_marcas_cliente', {
      'p_cliente_id': clienteId,
    });
    if (res is! Map) {
      throw StateError('Respuesta inesperada del servidor (marcas).');
    }
    final crudas = res['marcas'];
    if (crudas is! List) {
      throw StateError('Respuesta inesperada del servidor (marcas).');
    }
    // 1.36 H-C1 (136-562): las filas no-Map se CUENTAN y
    // se registran; si TODAS llegaron corruptas, la
    // consulta falla visible en vez de devolver un
    // «sin marcas» falso.
    final buenas = <MarcaServidor>[];
    var descartadas = 0;
    for (final f in crudas) {
      if (f is Map) {
        buenas.add(
            MarcaServidor.desdeRpc(Map<String, dynamic>.from(f)));
      } else {
        descartadas++;
      }
    }
    if (descartadas > 0) {
      AppLog.aviso('marcas_cliente', 'filas_descartadas',
          d: '$descartadas de ${crudas.length}');
    }
    if (buenas.isEmpty && crudas.isNotEmpty) {
      throw StateError('Respuesta inesperada del servidor (marcas).');
    }
    return buenas;
  }

  /// Verifica la marca [marcaId]: el servidor registra
  /// quién (el usuario conectado) y cuándo. La primera
  /// verificación manda: si otro del personal la verificó
  /// mientras tanto, la respuesta trae SU aval con
  /// `yaVerificada` en true y nada se pisa.
  Future<({MarcaServidor marca, bool yaVerificada})> verificar(
      int marcaId) async {
    final res = await _rpc('admin_verificar_marca', {
      'p_marca_id': marcaId,
    });
    if (res is! Map) {
      throw StateError('Respuesta inesperada del servidor (verificar).');
    }
    final cruda = res['marca'];
    if (cruda is! Map) {
      throw StateError('Respuesta inesperada del servidor (verificar).');
    }
    return (
      marca: MarcaServidor.desdeRpc(Map<String, dynamic>.from(cruda)),
      yaVerificada: res['ya_verificada'] == true,
    );
  }

  /// La cola de verificaciones pedidas por los clientes
  /// (`admin_verificaciones_marca_pendientes`): todas las
  /// marcas con premio que esperan el aval, de todos los
  /// clientes, la más antigua primero. El servidor ya
  /// filtra: un entrenador no recibe las de clientes
  /// protegidos (ni su nombre ni su teléfono); el dueño
  /// las ve todas. Sin caché, como el resto del servicio:
  /// la bandeja se lee en línea y un error nunca se pinta
  /// como una cola vacía.
  Future<List<SolicitudMarcaPendiente>> pendientes() async {
    final res = await _rpc('admin_verificaciones_marca_pendientes', {});
    if (res is! Map) {
      throw StateError('Respuesta inesperada del servidor (pendientes).');
    }
    final crudas = res['solicitudes'];
    if (crudas is! List) {
      throw StateError('Respuesta inesperada del servidor (pendientes).');
    }
    final buenas = <SolicitudMarcaPendiente>[];
    var descartadas = 0;
    for (final f in crudas) {
      if (f is Map) {
        buenas.add(SolicitudMarcaPendiente.desdeRpc(
            Map<String, dynamic>.from(f)));
      } else {
        descartadas++;
      }
    }
    if (descartadas > 0) {
      AppLog.aviso('marcas_cliente', 'pendientes_descartadas',
          d: '$descartadas de ${crudas.length}');
    }
    if (buenas.isEmpty && crudas.isNotEmpty) {
      throw StateError('Respuesta inesperada del servidor (pendientes).');
    }
    return buenas;
  }

  /// Rechaza la petición de verificación de la marca
  /// [marcaId] con el [motivo] que el cliente va a leer
  /// (`admin_rechazar_marca`). La primera resolución
  /// manda: si otro del personal ya la rechazó, la
  /// respuesta trae SU resolución con `yaRechazada` en
  /// true. Los deniegos de negocio (marca ya verificada,
  /// sin petición abierta, motivo vacío) llegan como
  /// cuerpo `{ok:false, error}` y se lanzan como
  /// [RechazoMarcaDenegado] con el código del servidor;
  /// las guardas de acceso (personal, protegido) las
  /// levanta el servidor como excepción, como al
  /// verificar.
  Future<ResolucionRechazoMarca> rechazar(
      int marcaId, String motivo) async {
    final res = await _rpc('admin_rechazar_marca', {
      'p_marca_id': marcaId,
      'p_motivo': motivo,
    });
    if (res is! Map) {
      throw StateError('Respuesta inesperada del servidor (rechazar).');
    }
    if (res['ok'] != true) {
      throw RechazoMarcaDenegado('${res['error'] ?? 'ERROR'}');
    }
    return ResolucionRechazoMarca(
      yaRechazada: res['ya_rechazada'] == true,
      motivo: res['motivo'] as String?,
      resueltaPor: res['resuelta_por'] as String?,
      resueltaRol: res['resuelta_rol'] as String?,
      resueltaEn: DateTime.tryParse('${res['resuelta_en'] ?? ''}'),
    );
  }
}

/// Una petición de verificación en la cola del personal,
/// tal como la devuelve `admin_verificaciones_marca_pendientes`.
class SolicitudMarcaPendiente {
  final int solicitudId;
  final int marcaId;
  final int clienteId;
  final String? clienteNombre;
  final String? clienteTelefono;
  final int ejercicioId;
  final String? ejercicioNombre;
  final double peso;
  final String fecha; // 'aaaa-mm-dd' de la marca
  final DateTime? solicitadaEn;

  const SolicitudMarcaPendiente({
    required this.solicitudId,
    required this.marcaId,
    required this.clienteId,
    this.clienteNombre,
    this.clienteTelefono,
    required this.ejercicioId,
    this.ejercicioNombre,
    required this.peso,
    required this.fecha,
    this.solicitadaEn,
  });

  factory SolicitudMarcaPendiente.desdeRpc(Map<String, dynamic> f) {
    return SolicitudMarcaPendiente(
      solicitudId: (f['solicitud_id'] as num?)?.toInt() ?? 0,
      marcaId: (f['marca_id'] as num?)?.toInt() ?? 0,
      clienteId: (f['cliente_id'] as num?)?.toInt() ?? 0,
      clienteNombre: f['cliente_nombre'] as String?,
      clienteTelefono: f['cliente_telefono'] as String?,
      ejercicioId: (f['ejercicio_id'] as num?)?.toInt() ?? 0,
      ejercicioNombre: f['ejercicio_nombre'] as String?,
      peso: (f['peso'] as num?)?.toDouble() ?? 0,
      fecha: '${f['fecha'] ?? ''}',
      solicitadaEn: DateTime.tryParse('${f['solicitada_en'] ?? ''}'),
    );
  }
}

/// El resultado de un rechazo aceptado por el servidor.
class ResolucionRechazoMarca {
  /// Otro del personal ya la había rechazado: la
  /// resolución vigente es la suya y nada se pisó.
  final bool yaRechazada;
  final String? motivo;
  final String? resueltaPor;
  final String? resueltaRol; // 'dueno' | 'entrenador'
  final DateTime? resueltaEn;

  const ResolucionRechazoMarca({
    required this.yaRechazada,
    this.motivo,
    this.resueltaPor,
    this.resueltaRol,
    this.resueltaEn,
  });
}

/// Deniego de negocio de `admin_rechazar_marca`: el
/// servidor respondió `{ok:false, error}` con [codigo]
/// ('MOTIVO_REQUERIDO' | 'MARCA_YA_VERIFICADA' |
/// 'SIN_SOLICITUD_PENDIENTE').
class RechazoMarcaDenegado implements Exception {
  final String codigo;
  const RechazoMarcaDenegado(this.codigo);
  @override
  String toString() => 'RechazoMarcaDenegado($codigo)';
}
