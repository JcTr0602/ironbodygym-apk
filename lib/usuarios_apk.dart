/// A10-16·n (SOL): lectura COMPARTIDA del meta local
/// `usuarios_apk` — la decodificación (getMeta +
/// jsonDecode + Map.from por fila) vivía copiada en tres
/// pantallas (Auditoría por persona, Auditoría silenciosa
/// y Editar incidencia), cada una con su filtro propio.
///
/// Este helper hace SOLO la lectura y la decodificación:
/// devuelve las filas crudas como mapas. Cada pantalla
/// conserva SU filtro y SU tolerancia al fallo (la
/// unificación NO toca quién aparece en cada lista: un
/// filtro distinto aquí sería un riesgo de privacidad).
/// Meta ausente o vacío -> lista vacía; un contenido
/// ilegible LANZA, y cada llamador decide (bitácora +
/// bandera de pantalla, o tragar en silencio, como hoy).
library;

import 'dart:convert';

import 'localdb.dart';

Future<List<Map<String, dynamic>>> leerUsuariosApk() async {
  final raw = await LocalDb.instance.getMeta('usuarios_apk');
  if (raw == null || raw.isEmpty) return const [];
  return [
    for (final u in jsonDecode(raw) as List)
      Map<String, dynamic>.from(u as Map),
  ];
}
