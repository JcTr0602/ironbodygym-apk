/// A10-25·n (1.50): token de secuencia de recargas — cada
/// recarga recibe un número y solo se pinta/aplica la
/// respuesta de la ÚLTIMA. Un booleano «ocupado» no basta:
/// dos recargas solapadas pueden terminar en orden inverso
/// y la vieja pisaría a la nueva. Compartido por las
/// pantallas de auditoría e incidencias.
class TokenRecarga {
  int _ultimo = 0;

  /// Emite el token de una recarga nueva (invalida las
  /// anteriores).
  int siguiente() => ++_ultimo;

  /// ¿Es [token] el de la última recarga emitida?
  bool esVigente(int token) => token == _ultimo;

  /// El último token emitido (0 si aún no hubo recargas).
  int get ultimo => _ultimo;
}
