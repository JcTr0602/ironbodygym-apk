/// P-GES-08 (Gestión 1.48, familia F-CARGA): CONTRATO ÚNICO DE
/// CARGA HONESTA para todas las pantallas.
///
/// Este archivo FIJA EL PATRÓN y los ayudantes compartidos. Las
/// demás familias (sync, caja, ficha, bandejas…) APLICAN el
/// contrato pantalla a pantalla en sus propias piezas; aquí no
/// vive ninguna pantalla.
///
/// El contrato, en cinco reglas:
///
/// 1. **Triestado por fuente, sin null ambiguo.** Cada fuente de
///    datos de una pantalla vive en un [EstadoFuente] con fase
///    explícita: `cargando`, `datos` o `error`. Un `valor == null`
///    NUNCA significa «falló»: significa «aún no hay dato bueno».
///    El fallo se lee de `fase == FaseCarga.error` y de `error`.
/// 2. **Generación que blinda también catch/finally.** Toda carga
///    corre bajo una [GuardiaGeneracion] (vía [CargadorFuente]):
///    si una carga nueva supera a la anterior, el resultado, el
///    error Y el `finally` de la vieja se descartan enteros —
///    ningún `finally` tardío baja banderas de la carga viva.
/// 3. **La recarga nunca sustituye el contenido bueno.** Al
///    recargar, el estado pasa a `cargando` CONSERVANDO el último
///    dato bueno; si la recarga falla, pasa a `error` CONSERVANDO
///    ese dato: el error se pinta SOBRE los datos (ver
///    `VistaFuente` en `ui/carga_honesta_widgets.dart`) y lleva
///    su hora (`horaError`, siempre de `ahoraHabana()` o del
///    reloj inyectado en tests).
/// 4. **Ningún héroe ni total depende de visitar otra pestaña.**
///    Cada pantalla crea y carga SUS PROPIAS fuentes al abrir
///    (un [CargadorFuente] por fuente, lanzados desde su
///    `initState`/carga inicial). Está prohibido leer el estado
///    ya cargado de otra pantalla para componer un total.
/// 5. **«Al día» / «todo cuadrado» / «sin casos» solo con TODAS
///    las fuentes verificadas.** Esas afirmaciones se piden a
///    [ResumenCarga.puedeAfirmarTodoBien] (vía [resumenCarga]),
///    nunca a una sola fuente ni a un vacío: una fuente en
///    `cargando` o en `error` —aunque conserve dato bueno—
///    bloquea la afirmación, y un conjunto SIN fuentes también.
///
/// Uso típico en una pantalla:
///
/// ```dart
/// final _fuente = CargadorFuente<List<Cliente>>();
/// // en initState / botón Reintentar:
/// await _fuente.cargar(() => LocalDb.instance.allMirror('clientes'));
/// // al pintar: VistaFuente(estado: _fuente.estado, ...)
/// ```
library;

import 'tiempo.dart';

/// Fase explícita de una fuente de datos. Ver [EstadoFuente].
enum FaseCarga { cargando, datos, error }

/// Estado inmutable de UNA fuente de datos de una pantalla.
///
/// Transiciones (siempre devuelven una instancia nueva):
/// - [EstadoFuente.cargando] → [aDatos] / [aError]
/// - [aCargando]: recarga; conserva el último dato bueno.
/// - [aDatos]: dato fresco verificado a una hora.
/// - [aError]: fallo a una hora; conserva el último dato bueno.
class EstadoFuente<T> {
  /// Fase actual: cargando, datos o error. Nunca se infiere.
  final FaseCarga fase;

  final T? _datoBueno;

  /// 1.50 (A7f-11): presencia EXPLÍCITA del dato bueno.
  /// Antes la presencia se infería de `_datoBueno != null`:
  /// con un `T` nullable, un null LEGÍTIMO verificado (p.
  /// ej. el `double?` sin precio base de reportes_plus, que
  /// tuvo que esquivar tieneDato a mano) caía en «cargando»
  /// perpetuo. La marca viaja con el estado en todas sus
  /// transiciones; las fábricas la fijan con un centinela:
  /// no pasar el argumento = sin dato; pasarlo (aunque sea
  /// null) = dato presente.
  final bool _hayDato;

  /// Hora (La Habana) en que se verificó [_datoBueno].
  final DateTime? horaDatoBueno;

  /// El fallo, solo cuando [fase] es [FaseCarga.error].
  final Object? error;

  /// Hora (La Habana) en que ocurrió [error]. El error se pinta
  /// sobre los datos CON esta hora: «no se pudo actualizar ·
  /// 14:32».
  final DateTime? horaError;

  const EstadoFuente._({
    required this.fase,
    T? datoBueno,
    bool hayDato = false,
    this.horaDatoBueno,
    this.error,
    this.horaError,
  })  : _datoBueno = datoBueno,
        _hayDato = hayDato;

  /// Centinela de «argumento no pasado» de las fábricas.
  static const Object _ausente = Object();

  /// Estado inicial / de recarga: aún sin verificar. Si se pasa
  /// [ultimoBueno], es una REcarga sobre contenido bueno: el
  /// dato se sigue pintando mientras se verifica.
  factory EstadoFuente.cargando({
    Object? ultimoBueno = _ausente,
    DateTime? horaUltimoBueno,
  }) {
    final hay = !identical(ultimoBueno, _ausente);
    return EstadoFuente._(
      fase: FaseCarga.cargando,
      datoBueno: hay ? ultimoBueno as T? : null,
      hayDato: hay,
      horaDatoBueno: horaUltimoBueno,
    );
  }

  /// Dato fresco: la fuente quedó VERIFICADA en [verificadoEn].
  factory EstadoFuente.datos(T valor, {required DateTime verificadoEn}) {
    return EstadoFuente._(
      fase: FaseCarga.datos,
      datoBueno: valor,
      hayDato: true,
      horaDatoBueno: verificadoEn,
    );
  }

  /// Fallo ocurrido en [ocurridoEn]. [ultimoBueno] (si lo hay)
  /// se conserva: el error se pinta sobre él, no en su lugar.
  factory EstadoFuente.error(
    Object error, {
    required DateTime ocurridoEn,
    Object? ultimoBueno = _ausente,
    DateTime? horaUltimoBueno,
  }) {
    final hay = !identical(ultimoBueno, _ausente);
    return EstadoFuente._(
      fase: FaseCarga.error,
      datoBueno: hay ? ultimoBueno as T? : null,
      hayDato: hay,
      horaDatoBueno: horaUltimoBueno,
      error: error,
      horaError: ocurridoEn,
    );
  }

  /// El dato que se puede PINTAR: el fresco si la fase es
  /// `datos`, o el último bueno conservado en `cargando`/`error`.
  /// `null` = todavía no hay nada bueno que pintar (nunca se
  /// lee como «la fuente falló»: eso lo dice [fase]).
  T? get valor => _datoBueno;

  /// Hay contenido bueno que pintar (fresco o conservado).
  /// 1.50 (A7f-11): es la marca explícita, no `valor != null`
  /// — un null verificado de un `T` nullable SÍ es dato.
  bool get tieneDato => _hayDato;

  bool get estaCargando => fase == FaseCarga.cargando;
  bool get conError => fase == FaseCarga.error;

  /// SOLO la fase `datos` verifica la fuente. Un dato bueno
  /// conservado bajo `cargando` o `error` NO verifica nada:
  /// no habilita «al día» ni totales (regla 5 del contrato).
  bool get verificada => fase == FaseCarga.datos;

  /// Pasa a recarga conservando el último dato bueno y su hora.
  EstadoFuente<T> aCargando() => EstadoFuente._(
        fase: FaseCarga.cargando,
        datoBueno: _datoBueno,
        hayDato: _hayDato,
        horaDatoBueno: horaDatoBueno,
      );

  /// Registra el dato fresco verificado en [hora].
  EstadoFuente<T> aDatos(T valor, DateTime hora) =>
      EstadoFuente.datos(valor, verificadoEn: hora);

  /// Registra el fallo ocurrido en [hora], conservando el
  /// último dato bueno y su hora.
  EstadoFuente<T> aError(Object e, DateTime hora) => EstadoFuente._(
        fase: FaseCarga.error,
        datoBueno: _datoBueno,
        hayDato: _hayDato,
        horaDatoBueno: horaDatoBueno,
        error: e,
        horaError: hora,
      );
}

/// Contador de generaciones de carga de una pantalla/fuente.
///
/// Cada carga nueva pide [nueva] y captura el número; tras cada
/// `await` —incluidos `catch` y `finally`— se pregunta
/// [vigente]: si otra carga ya pidió la suya, la vieja no toca
/// NADA (ni datos, ni error, ni banderas en su `finally`).
class GuardiaGeneracion {
  int _actual = 0;

  /// Generación vigente (0 = ninguna carga lanzada aún).
  int get actual => _actual;

  /// Abre una generación nueva y la devuelve. Todas las
  /// anteriores quedan superadas al instante.
  int nueva() => ++_actual;

  /// ¿Sigue [generacion] siendo la vigente?
  bool vigente(int generacion) => generacion == _actual;

  /// Invalida todo lo en vuelo sin abrir carga nueva (p. ej. al
  /// cambiar de cliente o de mes: lo que vuelva tarde se tira).
  void invalidar() => ++_actual;
}

/// Cargador de UNA fuente bajo el contrato: guarda el
/// [EstadoFuente] vigente y ejecuta lecturas blindadas por
/// generación en el éxito, en el `catch` y en el `finally`.
///
/// Una instancia por fuente y por pantalla; no se comparte
/// entre pantallas (regla 4 del contrato).
class CargadorFuente<T> {
  /// Reloj de las marcas de hora (dato verificado y error).
  /// Por defecto `ahoraHabana()`; inyectable en tests.
  final DateTime Function() _reloj;

  /// Guardia de generaciones de esta fuente.
  final GuardiaGeneracion guardia = GuardiaGeneracion();

  /// Estado vigente de la fuente. Empieza en `cargando` sin
  /// dato: nada se afirma hasta la primera verificación.
  EstadoFuente<T> estado = EstadoFuente<T>.cargando();

  CargadorFuente({DateTime Function()? reloj}) : _reloj = reloj ?? ahoraHabana;

  /// Ejecuta [leer] y aplica su desenlace SOLO si esta carga
  /// sigue vigente al llegar (también tras el `catch`).
  ///
  /// - Antes de leer, el estado pasa a `cargando` conservando
  ///   el último dato bueno: la pantalla no se vacía.
  /// - Éxito vigente: estado `datos` con la hora del reloj.
  /// - Fallo vigente: estado `error` con la hora del reloj,
  ///   conservando el último dato bueno. El error NO se relanza:
  ///   queda en el estado, que es quien lo pinta.
  /// - [alTerminar] corre en el `finally` SOLO si esta carga
  ///   sigue vigente: es el sitio de bajar banderas (`_cargando
  ///   = false`) sin que una carga superada las baje por otra.
  ///
  /// Devuelve `true` si ESTA carga dejó su desenlace (dato o
  /// error) en el estado; `false` si fue superada por otra
  /// carga y su desenlace se descartó entero.
  Future<bool> cargar(
    Future<T> Function() leer, {
    void Function()? alTerminar,
    // 1.50 A7f-09: timeout OPCIONAL por fuente y generoso.
    // Sin él, la lectura dura lo que dure (el contrato de
    // siempre); con él, el vencimiento cae al `catch` como
    // un error más de la fuente (estado `error` con su
    // último dato bueno), nunca como un cuelgue mudo.
    Duration? timeout,
  }) async {
    final gen = guardia.nueva();
    estado = estado.aCargando();
    try {
      final valor = await (timeout == null
          ? leer()
          : leer().timeout(timeout));
      if (!guardia.vigente(gen)) return false;
      estado = estado.aDatos(valor, _reloj());
      return true;
    } catch (e) {
      if (!guardia.vigente(gen)) return false;
      estado = estado.aError(e, _reloj());
      return true;
    } finally {
      if (guardia.vigente(gen)) alTerminar?.call();
    }
  }

  /// Descarta todo lo en vuelo y vuelve a `cargando` conservando
  /// el último dato bueno (p. ej. al cambiar el sujeto de la
  /// pantalla sin lanzar aún la carga nueva).
  void invalidar() {
    guardia.invalidar();
    estado = estado.aCargando();
  }
}

/// Veredicto conjunto de las fuentes de una pantalla, calculado
/// con [resumenCarga]. Es la ÚNICA puerta para afirmar «al día»,
/// «todo cuadrado» o «sin casos» y para componer héroes/totales.
class ResumenCarga {
  /// Nº total de fuentes del conjunto.
  final int total;

  /// Nº de fuentes en fase `datos` (verificadas).
  final int verificadas;

  /// Nº de fuentes en fase `error`.
  final int enError;

  /// Nº de fuentes aún en fase `cargando`.
  final int cargando;

  /// Nombres de las fuentes en `error` (para nombrar el fallo
  /// primero, por fuente).
  final List<String> fuentesEnError;

  /// Nombres de las fuentes NO verificadas (cargando o error),
  /// en el orden del mapa recibido.
  final List<String> fuentesPendientes;

  const ResumenCarga({
    required this.total,
    required this.verificadas,
    required this.enError,
    required this.cargando,
    required this.fuentesEnError,
    required this.fuentesPendientes,
  });

  /// TODAS las fuentes verificadas y al menos una fuente: solo
  /// entonces la pantalla puede decir «al día», «todo
  /// cuadrado» o «sin casos». Un conjunto vacío NO afirma nada.
  bool get puedeAfirmarTodoBien => total > 0 && verificadas == total;

  bool get hayError => enError > 0;

  /// Queda alguna fuente sin verificar (cargando o en error).
  bool get incompleto => !puedeAfirmarTodoBien;

  /// Calcula un héroe/total SOLO si todas las fuentes están
  /// verificadas; si no, devuelve `null` (la pantalla pinta el
  /// estado de carga/error, no una cifra a medias). [calcular]
  /// ni siquiera se invoca con el conjunto incompleto.
  R? totalSiVerificado<R>(R Function() calcular) =>
      puedeAfirmarTodoBien ? calcular() : null;
}

/// Resume el conjunto de fuentes de una pantalla, nombradas.
///
/// ```dart
/// final resumen = resumenCarga({
///   'pagos': _pagos.estado,
///   'cola': _cola.estado,
/// });
/// if (resumen.puedeAfirmarTodoBien) ... // «Todo cuadrado»
/// ```
ResumenCarga resumenCarga(Map<String, EstadoFuente<dynamic>> fuentes) {
  var verificadas = 0;
  var enError = 0;
  var cargando = 0;
  final fuentesEnError = <String>[];
  final fuentesPendientes = <String>[];
  for (final entrada in fuentes.entries) {
    final e = entrada.value;
    if (e.verificada) {
      verificadas++;
    } else {
      fuentesPendientes.add(entrada.key);
      if (e.conError) {
        enError++;
        fuentesEnError.add(entrada.key);
      } else {
        cargando++;
      }
    }
  }
  return ResumenCarga(
    total: fuentes.length,
    verificadas: verificadas,
    enError: enError,
    cargando: cargando,
    fuentesEnError: fuentesEnError,
    fuentesPendientes: fuentesPendientes,
  );
}
