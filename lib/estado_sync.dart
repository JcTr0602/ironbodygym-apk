/// P-GES-12 (1.48, B11-P19/P20/P21): EL MAPEO ÚNICO del
/// estado de sincronización.
///
/// Antes el mismo estado se traducía en TRES sitios con
/// precedencias escritas a mano (la variante del banner
/// deprecado, la píldora y el icono de cabecera): cualquier
/// matiz nuevo había que replicarlo en todos o las
/// superficies se contradecían (la historia de esta
/// pantalla está llena de eso). El Centro compone una
/// CUARTA precedencia, la de mostrador — ver la excepción
/// nombrada más abajo antes de «unificarla».
///
/// Aquí vive LA tabla de precedencia cerrada, pura y sin
/// dependencias de Flutter ni del motor: recibe los datos
/// primitivos de la foto y devuelve el estado canónico con
/// su palabra visible. Las superficies de ESTADO (cabecera,
/// banner legado, píldora) derivan de este resultado.
///
/// EXCEPCIÓN NOMBRADA (1.48, al cerrar P-GES-12): el
/// veredicto de MOSTRADOR del Centro (resumenMostradorSync)
/// conserva su precedencia propia adjudicada en 136-892
/// (lo accionable primero: pendientes y fallos fuera de
/// cola mandan sobre «sin conexión»), que COLISIONA con
/// esta tabla en el orden sinConexion/porSubir — ambas
/// están fijadas por tests de adjudicaciones distintas
/// (gestion129 para el banner, ha1_sync_136 para el
/// Centro). Unificarlas exige decidir cuál de las dos
/// precedencias adjudicadas gana: queda como bandera
/// para Jc, no se funden por construcción.
///
/// Precedencia (de arriba a abajo, la primera que casa
/// manda):
///  1. errorVivo — la fase de la corrida es error.
///  2. enCurso — subiendo/bajando/fotos.
///  3. sinConexion — línea comprobada en falso.
///  4. porSubir — cola de subida con pendientes.
///  5. fueraColaFallos — trabajo fallido fuera de la cola
///     (revisión, rechazadas sin reconocer, errores).
///  6. fueraColaSinLeer — el conteo fuera de cola no se
///     pudo leer: sin verificar, jamás «al día».
///  7. novedades — el servidor tiene cambios por bajar.
///  8. avisoPersistido — el error de corrida persistido.
///  9. sinVerificar — novedades sin leer (null) o nunca se
///     sincronizó: neutro, jamás verde falso.
/// 10. alDia — SOLO con sincronización comprobada: línea
///     leída, novedades leídas en falso, cola vacía, fuera
///     de cola leído en cero, sin aviso y con al menos una
///     sincronización buena registrada.
library;

/// Estado canónico de sincronización (P-GES-12).
enum EstadoSyncCanonico {
  errorVivo,
  enCurso,
  sinConexion,
  porSubir,
  fueraColaFallos,
  fueraColaSinLeer,
  novedades,
  avisoPersistido,
  sinVerificar,
  alDia,
}

/// Datos primitivos de la foto que el mapeo juzga. Los
/// rellena cada superficie desde su SyncStatus; el mapeo
/// no conoce el motor.
typedef FotoEstadoSync = ({
  bool faseError,
  bool faseEnCurso,
  bool? enLinea,
  int pendientes,
  int fueraColaFallos,
  int fueraColaRutinarios,
  bool fueraColaSinLeer,
  bool? hayNovedades,
  bool hayAvisoPersistido,
  bool huboSyncBuena,
});

/// Resultado del mapeo: el estado, su palabra visible
/// junto al icono y si la superficie debe pintarlo como
/// error (tira de error con causa y Reintentar).
typedef ResultadoEstadoSync = ({
  EstadoSyncCanonico estado,
  String palabra,
  bool esError,
});

/// LA tabla de precedencia (P-GES-12). PURA.
ResultadoEstadoSync mapearEstadoSync(FotoEstadoSync f) {
  if (f.faseError) {
    return (
      estado: EstadoSyncCanonico.errorVivo,
      palabra: 'Error',
      esError: true,
    );
  }
  if (f.faseEnCurso) {
    return (
      estado: EstadoSyncCanonico.enCurso,
      palabra: 'Sincronizando',
      esError: false,
    );
  }
  if (f.enLinea == false) {
    return (
      estado: EstadoSyncCanonico.sinConexion,
      palabra: 'Sin conexión',
      esError: false,
    );
  }
  // Lo rutinario fuera de la cola (fotos y comprobantes
  // esperando su turno) ES «por subir»: suma a esta rama,
  // como en el desglose y en el veredicto del Centro.
  final porSubir = f.pendientes + f.fueraColaRutinarios;
  if (porSubir > 0) {
    return (
      estado: EstadoSyncCanonico.porSubir,
      palabra: porSubir == 1 ? '1 por subir' : '$porSubir por subir',
      esError: false,
    );
  }
  if (f.fueraColaFallos > 0) {
    return (
      estado: EstadoSyncCanonico.fueraColaFallos,
      palabra: f.fueraColaFallos == 1
          ? '1 por atender'
          : '${f.fueraColaFallos} por atender',
      esError: false,
    );
  }
  if (f.fueraColaSinLeer) {
    return (
      estado: EstadoSyncCanonico.sinVerificar,
      palabra: 'Sin verificar',
      esError: false,
    );
  }
  if (f.hayNovedades == true) {
    return (
      estado: EstadoSyncCanonico.novedades,
      palabra: 'Hay novedades',
      esError: false,
    );
  }
  if (f.hayAvisoPersistido) {
    return (
      estado: EstadoSyncCanonico.avisoPersistido,
      palabra: 'Falló la sincronización',
      esError: true,
    );
  }
  // 1.50 (A1-21·c): la regla 10 escrita arriba manda —
  // «al día» exige línea LEÍDA: con la línea desconocida
  // (enLinea == null) la puerta final también cae a
  // sinVerificar. Antes solo bloqueaba enLinea == false
  // y el falso verde era alcanzable con línea sin leer.
  if (f.hayNovedades == null || !f.huboSyncBuena || f.enLinea == null) {
    return (
      estado: EstadoSyncCanonico.sinVerificar,
      palabra: 'Sin verificar',
      esError: false,
    );
  }
  return (
    estado: EstadoSyncCanonico.alDia,
    palabra: 'Al día',
    esError: false,
  );
}

/// Desglose de pendientes con sus tres estados (P-GES-12,
/// B11-P20): lo que falta por subir, lo que espera
/// confirmación del servidor y lo que falló y hay que
/// atender — tres cifras que no se suman entre sí porque
/// no son lo mismo. PURO.
typedef DesglosePendientesSync = ({
  int porSubir,
  int esperandoConfirmacion,
  int porAtender,
});

DesglosePendientesSync desglosePendientesSync({
  required int pendientesCola,
  required int enviadasSinConfirmar,
  required int fallosFueraCola,
  required int rutinariosFueraCola,
}) =>
    (
      porSubir: pendientesCola + rutinariosFueraCola,
      esperandoConfirmacion: enviadasSinConfirmar,
      porAtender: fallosFueraCola,
    );

/// Texto del desglose en una línea, solo con las partes
/// que existen (filas en cero fuera). PURO.
String textoDesglosePendientesSync(DesglosePendientesSync d) {
  final partes = <String>[
    if (d.porSubir > 0) '${d.porSubir} por subir',
    if (d.esperandoConfirmacion > 0)
      '${d.esperandoConfirmacion} esperando confirmación',
    if (d.porAtender > 0) '${d.porAtender} por atender',
  ];
  return partes.isEmpty ? 'Nada pendiente' : partes.join(' · ');
}
