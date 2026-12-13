/// 1.50 (A10-12·a): detección COMÚN de errores por UNIÓN
/// de marcadores. Antes, el login (sis_admin), el cambio
/// de clave (auth) y el log (app_log) llevaban listas
/// divergentes: el mismo fallo de red se presentaba como
/// reintentable en una pantalla y como genérico en otra
/// (p. ej. `RetryableFetch` solo lo reconocía auth).
///
/// Aquí vive SOLO la detección compartida para los
/// mensajes de usuario; cada contexto conserva SU texto
/// (login y cambio de clave no dicen lo mismo).
/// app_log.esErrorAsyncNoFatal sigue aparte a propósito:
/// su regla es más estricta (exige el endpoint de token)
/// porque decide si un error async es crash o no.

/// Marcadores de fallo de red (en minúsculas; la
/// comparación es sin distinción de mayúsculas).
const List<String> marcadoresErrorRed = [
  'socketexception',
  'timeoutexception',
  'timed out',
  'timeout',
  'retryablefetch',
  'failed host lookup',
  'networkexception',
  'network',
  'socket',
  'conexi',
];

/// Marcadores de credenciales rechazadas.
const List<String> marcadoresCredencialesInvalidas = [
  'invalid login credentials',
  'invalid_credentials',
  'invalid',
  'credentials',
  'credenciales',
];

bool _contieneAlguno(String textoMinusculas, List<String> marcadores) =>
    marcadores.any(textoMinusculas.contains);

/// ¿El error huele a fallo de red/conexión?
bool esErrorDeRed(Object error) =>
    _contieneAlguno('$error'.toLowerCase(), marcadoresErrorRed);

/// ¿El error huele a credenciales rechazadas?
bool esErrorDeCredenciales(Object error) => _contieneAlguno(
    '$error'.toLowerCase(), marcadoresCredencialesInvalidas);
