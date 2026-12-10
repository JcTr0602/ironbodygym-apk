/// Ayuda para entrenadores.
///
/// Secciones plegables por tema + "Lo Nuevo" con la versión actual destacada.
/// Contenido revisado a fondo en la v1.4.2 (rescate de Ayuda): las
/// guías viejas mandaban a botones que ya no existen y daban cifras
/// de un motor de sync anterior. Regla: nada de frecuencias ni
/// absolutos sin verificar en el código vigente.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth.dart';
import '../config.dart';
import '../novedades.dart';
import '../version_app.dart';
import 'app_bar.dart';
import 'componentes.dart';
import 'diseno.dart';

class AyudaScreen extends StatefulWidget {
  /// P-GES-72: sonda de rol para tests; en producción el rol
  /// sale de la sesión (AuthService.esSoloLectura).
  final bool? soloLecturaParaTest;
  const AyudaScreen({super.key, this.soloLecturaParaTest});

  @override
  State<AyudaScreen> createState() => _AyudaScreenState();
}

class _AyudaScreenState extends State<AyudaScreen> {
  final _buscador = TextEditingController();
  String _consulta = '';
  final _clavesTema = <String, GlobalKey>{};

  @override
  void dispose() {
    _buscador.dispose();
    super.dispose();
  }

  GlobalKey _claveDe(String tema) =>
      _clavesTema.putIfAbsent(tema, () => GlobalKey());

  /// P-GES-72: audiencia por rol — una cuenta de solo lectura
  /// no recibe instrucciones de operar (cobrar, inscribir…):
  /// esas secciones no se le pintan.
  bool get _soloLectura {
    final sonda = widget.soloLecturaParaTest;
    if (sonda != null) return sonda;
    try {
      return AuthService().esSoloLectura;
    } catch (_) {
      return false;
    }
  }

  void _irATema(String tema) {
    final ctx = _clavesTema[tema]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx,
        duration: AppMovimiento.larga,
        curve: AppMovimiento.curvaSuave);
  }

  @override
  Widget build(BuildContext context) {
    // 1.36 H-C3 (136-1034, GF-070): la consulta se guarda
    // SIN recortar (el trim por tecla impedía escribir
    // frases con espacios); se normaliza AQUÍ, al filtrar.
    final q = _sinAcentosAyuda(_consulta.trim());
    final buscando = q.isNotEmpty;
    bool coincide(_SeccionAyuda s, String nombreTema) =>
        !buscando ||
        _sinAcentosAyuda(s.titulo).contains(q) ||
        _sinAcentosAyuda(s.texto).contains(q) ||
        // 136-1034: también coincide el NOMBRE DEL TEMA.
        _sinAcentosAyuda(nombreTema).contains(q);
    final hijos = <Widget>[];
    var resultados = 0;
    // P-GES-72: el buscador TAMBIÉN recorre las novedades.
    final novedadesBuscadas = !buscando
        ? const <(String, String)>[]
        : [
            for (final n in novedades)
              for (final c in n.cambios)
                if (_sinAcentosAyuda(c).contains(q)) (n.version, c),
          ];
    resultados += novedadesBuscadas.length;
    for (final t in _temasAyuda) {
      final ss = t.secciones
          .where((s) =>
              (!_soloLectura || !s.operativa) && coincide(s, t.nombre))
          .toList();
      resultados += ss.length;
      if (ss.isEmpty) continue;
      hijos.add(_Tema(t.nombre, key: _claveDe(t.nombre)));
      for (final s in ss) {
        hijos.add(_Seccion(
          s.titulo,
          s.texto,
          // F2F-12 (107-09): la key distingue SOLO buscar/
          // no buscar: al REFINAR la consulta la sección no
          // se recrea y no se re-expande contra el cierre
          // manual del usuario (antes la key llevaba la
          // consulta y cada tecla la re-expandía).
          key: ValueKey('ayuda-${s.titulo}-$buscando'),
          icono: s.icono,
          color: s.color,
          expandida: buscando,
        ));
      }
    }
    if (buscando && novedadesBuscadas.isNotEmpty) {
      hijos.insert(
        0,
        _Seccion(
          'Lo Nuevo',
          [
            for (final (v, c) in novedadesBuscadas) 'v$v · $c',
          ].join('\n'),
          icono: Icons.new_releases_rounded,
          color: AppColores.naranja,
          expandida: true,
        ),
      );
    }
    if (_soloLectura) {
      hijos.insert(
        0,
        const _Seccion(
          'Tu cuenta es de solo lectura',
          'Puedes consultar la información del gym, pero no '
          'registrar cobros ni cambios: por eso esta ayuda no '
          'trae las instrucciones de operar. Si necesitas '
          'hacer algo en la app, pídeselo al dueño.',
          icono: Icons.lock_rounded,
        ),
      );
    }
    if (buscando && resultados == 0) {
      hijos.insert(
        0,
        EstadoVacio(
            icono: Icons.search_off_rounded,
            titulo: 'Sin resultados',
            subtitulo:
                'Nada en la ayuda coincide con «$_consulta». '
                'Prueba con otra palabra.'),
      );
    } else {
      // F2F-12 (107-03): «Lo Nuevo» va DESPUÉS de la ayuda
      // operativa (es decisión de la casa que el changelog
      // se vea, pero no tapando las instrucciones de trabajo
      // al abrir la pantalla).
      hijos.add(_novedadesCard(context));
      hijos.add(Padding(
        padding:
            const EdgeInsets.symmetric(vertical: AppEspacio.md),
        child: ConVersion(
          builder: (v) => Text(
            'Iron Body Gestión · versión $v',
            style: AppTexto.minuscula.copyWith(
                color: AppColores.textoSecundario(context)),
            textAlign: TextAlign.center,
          ),
        ),
      ));
    }
    return Scaffold(
      appBar: appBarIron(context, 'Ayuda'),
      body: Column(
        children: [
          // SL-10 G13-2 (sync-una-vez): sin banda de sync
          // en Ayuda — el estado lo dice una sola vez el
          // icono de la cabecera de la app.
          // 1.30 (Oleada D6, UI130-21): buscador en vivo
          // (título y cuerpo, sin acentos) con las
          // coincidencias auto-expandidas y su conteo;
          // la fila de temas queda fija sobre la lista
          // y cada chip desplaza hasta su tema. «Lo
          // Nuevo» se oculta al buscar; un tema sin
          // coincidencias no aparece.
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.sm, AppEspacio.lg,
                AppEspacio.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CampoTexto(
                  controller: _buscador,
                  hint: 'Buscar en la ayuda…',
                  icono: Icons.search_rounded,
                  // 136-1034: sin trim por tecla.
                  onChanged: (v) => setState(() => _consulta = v),
                ),
                // F2F-12 (107-06): el conteo de resultados va
                // AQUÍ, junto al buscador que lo produce.
                if (buscando)
                  Padding(
                    padding: const EdgeInsets.only(top: AppEspacio.xs),
                    child: Text(
                        '$resultados resultado${resultados == 1 ? '' : 's'}',
                        style: AppTexto.metadato.copyWith(
                            color:
                                AppColores.textoSecundario(context))),
                  ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, AppEspacio.xs, AppEspacio.lg,
                AppEspacio.sm),
            child: Row(
              children: [
                // 1.36 H-C3 (136-1034, GF-070): al buscar,
                // los chips de temas SIN coincidencias se
                // ocultan (antes quedaban todos y llevaban a
                // temas que ya no están en la lista).
                for (final t in _temasAyuda)
                  if (t.secciones.any((s) =>
                      (!_soloLectura || !s.operativa) &&
                      coincide(s, t.nombre))) ...[
                    ActionChip(
                      label: Text(t.nombre,
                          style: AppTexto.etiqueta),
                      onPressed: () => _irATema(t.nombre),
                    ),
                    const SizedBox(width: AppEspacio.sm),
                  ],
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppEspacio.lg),
              children: hijos,
            ),
          ),
        ],
      ),
    );
  }

  /// Tarjeta "Lo Nuevo": la versión actual destacada, las anteriores plegadas.
  /// Tarjeta "Lo Nuevo" v1.1.1: cabecera con gradiente, cambios con
  /// iconos y versiones anteriores con chips. Ya no es plegable la actual.
  Widget _novedadesCard(BuildContext context) {
    if (novedades.isEmpty) return const SizedBox.shrink();
    final actual = novedades.first;
    final anteriores = novedades.skip(1).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.md),
      child: Tarjeta(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Cabecera «Lo Nuevo» — 1.30 D1 (UI130-01):
            // fuera el blanco sobre el gradiente naranja
            // (1,83/2,73): la cabecera pasa a carbón con
            // acento naranja y el chip de versión a
            // carbonProfundo con texto blanco.
            Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              decoration: const BoxDecoration(
                gradient: AppColores.gradienteCarbon,
                borderRadius: BorderRadius.vertical(
                    top: Radius.circular(AppRadio.lg)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      color: AppColores.carbonProfundo,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.new_releases_rounded,
                        color: AppColores.naranja, size: 24),
                  ),
                  const SizedBox(width: AppEspacio.md),
                  Expanded(
                    child: Text('Lo Nuevo',
                        style: AppTexto.titulo.copyWith(color: Colors.white)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: AppEspacio.xs),
                    decoration: BoxDecoration(
                      color: AppColores.carbonProfundo,
                      borderRadius:
                          BorderRadius.circular(AppRadio.chip),
                    ),
                    child: Text('v${actual.version}',
                        style: AppTexto.secundario.copyWith(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
            // Cambios de la versión actual, con iconos
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
              child: Column(
                children: [
                  for (final c in actual.cambios)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 5, horizontal: AppEspacio.sm),
                      child: Row(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(Icons.check_circle_rounded,
                                size: 18,
                                color: AppColores.textoSecundario(context)),
                          ),
                          const SizedBox(width: AppEspacio.sm),
                          Expanded(
                            child: Text(c,
                                style: AppTexto.cuerpo.copyWith(
                                    height: 1.35)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (anteriores.isNotEmpty)
              Theme(
                data: ThemeData(
                    dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(
                      horizontal: AppEspacio.lg),
                  title: Text('Versiones anteriores',
                      style: AppTexto.secundario.copyWith(color: AppColores.textoSecundario(
                              context))),
                  children: [
                    for (final n in anteriores) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            16, 4, 16, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding:
                                const EdgeInsets.symmetric(
                                    horizontal: AppEspacio.sm,
                                    vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColores.carbonProfundo,
                              borderRadius:
                                  BorderRadius.circular(AppRadio.chip),
                            ),
                            child: Text('v${n.version}',
                                style: AppTexto.secundario.copyWith(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ),
                      // F2F-12 (107-04): las anteriores usan
                      // LA MISMA fila que la actual (mismo
                      // icono, mismo cuerpo, mismo ritmo):
                      // un solo sistema de changelog.
                      for (final c in n.cambios)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 5, horizontal: AppEspacio.sm),
                          child: Row(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding:
                                    const EdgeInsets.only(top: 2),
                                child: Icon(
                                    Icons.check_circle_rounded,
                                    size: 18,
                                    color: AppColores.textoSecundario(
                                        context)),
                              ),
                              const SizedBox(width: AppEspacio.sm),
                              Expanded(
                                child: Text(c,
                                    style: AppTexto.cuerpo
                                        .copyWith(height: 1.35)),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: AppEspacio.sm),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: AppEspacio.xs),
          ],
        ),
      ),
    );
  }
}

/// 1.30 (Oleada D6, UI130-21): los temas y las
/// secciones de Ayuda como DATOS — los mismos
/// títulos y textos de siempre, intactos — para que
/// el buscador filtre y auto-expanda sobre esta
/// misma lista, sin duplicar contenido.
const _temasAyuda = <_TemaAyuda>[
    _TemaAyuda('Tu trabajo diario', [
    _SeccionAyuda(
      'Inscribir un cliente',
      '1. En el inicio, toca el botón naranja del rayo (abajo '
      'a la derecha) y elige "Inscribir".\n'
      '2. Escribe el nombre y, si quieres, teléfono, carnet y foto.\n'
      '3. Elige el tipo de pago y confirma el resumen.\n'
      '4. Si ya existe alguien parecido, la app te avisa '
      'antes de duplicarlo.\n\n'
      'Todo se guarda en el teléfono aunque no haya internet.',
      icono: Icons.edit_note_rounded,
      color: AppColores.info,
      operativa: true,
    ),
    _SeccionAyuda(
      'Cobrar una mensualidad',
      '1. Busca al cliente o ábrelo desde las listas.\n'
      '2. En su ficha, el botón principal es "Cobrar": abre '
      'el cobro completo (también hay un botón de cobro en '
      'cada fila de la lista general). "Renovar" es solo un '
      'atajo secundario para cobrar 1 mes.\n'
      '3. Elige el tipo de pago (mensual, semanal, quincenal '
      'u ofertas como "Oferta 50%") y el método: efectivo o '
      'transferencia.\n'
      '4. Confirma el resumen.\n\n'
      'Si está vencido, en su ficha verás "Renovación rápida" '
      'para cobrarle 1 mes con un toque.',
      icono: Icons.payments_rounded,
      color: AppColores.exito,
      operativa: true,
    ),
    _SeccionAyuda(
      'Pago diario',
      'Para quien entrena un día suelto.\n'
      'En el inicio, toca el botón del rayo y elige '
      '"Pago diario". Queda registrado en tu turno y en tu '
      'pendiente si es en efectivo.',
      icono: Icons.receipt_long_rounded,
      color: AppColores.infoOscuro,
      operativa: true,
    ),
    _SeccionAyuda(
      'Las listas',
      '• Hoy: vencen hoy.\n'
      '• Por vencer: vencen en los próximos 3 días (sin '
      'contar los de hoy).\n'
      '• Atrasados -30d: vencidos hace menos de un mes.\n'
      '• Atrasados +30d: vencidos hace más de un mes.\n'
      '• Al día: clientes activos con su pago corriente.\n\n'
      'Toca Pagar en cualquier fila para cobrar sin entrar '
      'a la ficha.',
      icono: Icons.list_alt_rounded,
      color: AppColores.info,
    ),
    _SeccionAyuda(
      'Mi turno',
      'Tus cobros de hoy, tu cierre de turno y tu pendiente '
      'a entregar. Con tu usuario solo ves tus números.',
      icono: Icons.person_rounded,
      color: AppColores.infoOscuro,
    ),
    _SeccionAyuda(
      'Avisos WhatsApp de hoy',
      'El botón de avisos del inicio junta lo del día: '
      'cumpleaños, clientes que vencen hoy, por vencer y '
      'recibos de pago.\n\n'
      'Al tocar un aviso se abre TU WhatsApp con el mensaje '
      'ya escrito; tú decides si lo envías. La app no '
      'envía nada sola.',
      icono: Icons.chat_rounded,
      color: AppColores.exito,
    ),
    _SeccionAyuda(
      'Foto del cliente',
      'Al poner o cambiar la foto puedes acercarla y '
      'moverla para encuadrar el rostro: lo que dejes en '
      'el cuadro es lo que se guarda.\n\n'
      'Para quitarla, en la ficha toca "Eliminar foto" '
      '(funciona aunque la foto nunca se haya descargado '
      'en este teléfono).',
      icono: Icons.photo_camera_rounded,
      color: AppColores.info,
    ),
    ]),
    _TemaAyuda('Dinero', [
    _SeccionAyuda(
      'Precios vigentes',
      'Desde el 1 de diciembre de 2026:\n'
      '• Mensualidad: 4.000 CUP en efectivo · 5.000 CUP '
      'por transferencia.\n'
      '• Mensualidad de menores: 3.000 CUP — un menor '
      'SIEMPRE abre en 3.000, sin excepción.\n'
      '• 15 días: 2.000 CUP · Semana: 1.000 CUP · '
      'Día: 500 CUP.\n'
      '• "Oferta 50%" (2.000 CUP): no es una promoción '
      'pública; la asigna el dueño A MANO, caso a caso. '
      'Nunca se preselecciona sola.',
      icono: Icons.price_change_rounded,
      color: AppColores.exito,
    ),
    _SeccionAyuda(
      'Pendiente a entregar',
      'Es el efectivo que cobraste (pagos, diarios y ventas '
      'en efectivo) y aún no le entregaste al dueño. '
      'Baja cuando el dueño hace el arqueo y confirma la '
      'entrega; no es un error.\n\n'
      'Las transferencias no entran aquí: van directo a '
      'la cuenta del dueño.\n\n'
      'Y si el DUEÑO cobra en efectivo con su propia '
      'cuenta, ese dinero no genera pendiente a entregar '
      'de nadie: ya está en su caja (es así por diseño, '
      'no un fallo de sincronización).',
      icono: Icons.handshake_rounded,
      color: AppColores.exito,
    ),
    _SeccionAyuda(
      'Cobro por transferencia',
      'Muestra los datos de las tarjetas para que el cliente '
      'transfiera y confirme por WhatsApp al móvil de '
      'confirmación que aparece en esa pantalla.',
      icono: Icons.smartphone_rounded,
      color: AppColores.infoOscuro,
    ),
    _SeccionAyuda(
      'Suplementos',
      'Para vender: busca el producto (o el cliente, si la '
      'venta es suya), elige cantidad y moneda (CUP o USD) '
      'y confirma. Puedes enviar el comprobante por '
      'WhatsApp.\n\n'
      'Si un producto se vende a crédito queda como fiado '
      'hasta que se salde — y ojo: una venta FIADA no da '
      'el mes de promoción gratis.\n\n'
      'El margen de un suplemento se calcula sobre el '
      'PRECIO DE VENTA. El dueño controla el stock, los '
      'márgenes y los fiados desde Administración.',
      icono: Icons.medication_rounded,
      color: AppColores.info,
    ),
    _SeccionAyuda(
      'Nómina (solo dueño)',
      'En Administración → Nómina: la base es el número de '
      'clientes que pagaron el mes, por la tarifa de cada '
      'entrenador, más los bonos. La app la pre-calcula '
      'sola.\n\n'
      'Ojo: quien paga este mes pero su cobertura vence '
      'dentro del propio mes (por ejemplo un semanal) no '
      'entra en la base de este mes.',
      icono: Icons.calculate_rounded,
      color: AppColores.exito,
    ),
    ]),
    _TemaAyuda('Servicios y Plus', [
    _SeccionAyuda(
      'Servicios y dosis',
      'Los suplementos por dosis se venden desde pomos: '
      'hay un pomo PRINCIPAL del dueño y un pomo por '
      'entrenador. Rellenar un pomo mueve dosis del '
      'principal al del entrenador, y cada venta descuenta '
      'del pomo de quien vende.\n\n'
      'Los entrenadores NO ven cuántas dosis tienen en su '
      'pomo; el dueño sí lo ve todo. El agua es stock común.\n\n'
      'En una venta de dosis no se puede vender "a nombre '
      'de" otro entrenador: vende el titular del pomo (o el '
      'dueño desde su pomo). Es diseño, no un error.',
      icono: Icons.science_rounded,
      color: AppColores.info,
    ),
    _SeccionAyuda(
      'Plus y reservas de invitados',
      'El Plus es una suscripción DIGITAL de la app de '
      'clientes: quien lo paga es cliente de la app, no '
      'una "cuenta gratis", y no se da por hecho que '
      'entrene en Iron Body.\n\n'
      'Un invitado puede reservar un suplemento: es una '
      'SOLICITUD que se guarda 24 horas y se paga al '
      'recoger en el gym. Nadie la "confirma" desde la '
      'app: si no se recoge en 24 horas, caduca.',
      icono: Icons.workspace_premium_rounded,
      color: AppColores.info,
    ),
    ]),
    _TemaAyuda('Gestión', [
    _SeccionAyuda(
      'Control de Acceso',
      'En Administración → Control de Acceso, con dos '
      'pestañas:\n\n'
      '• Entrenadores: los usuarios de esta app de gestión '
      'y sus turnos.\n'
      '• Clientes: el acceso de cada cliente a su app. '
      'Ahí generas o reseteas su PIN y, con el botón de '
      'tres puntos de cada tarjeta, tienes las opciones '
      'rápidas (ver ficha, avisar por WhatsApp y más).\n\n'
      'Si un día el registro automático de turnos falló, '
      'el dueño puede marcar el turno a mano. El horario '
      'semanal de turnos lo define el dueño en '
      'Administración → Horario.',
      icono: Icons.badge_rounded,
      color: AppColores.info,
    ),
    _SeccionAyuda(
      'Adopción y Campaña WA (solo dueño)',
      'En Control de Acceso → Clientes:\n\n'
      '• Adopción: cuántos clientes ya tienen acceso a su '
      'app y cuántos la han activado.\n'
      '• Campaña WA: una tanda guiada para invitar por '
      'WhatsApp a los clientes que faltan, uno por uno '
      '(máximo 40 por tanda). La app prepara cada mensaje '
      'y recuerda por dónde quedaste; el envío siempre '
      'lo haces tú desde tu WhatsApp.',
      icono: Icons.campaign_rounded,
      color: AppColores.naranja,
    ),
    _SeccionAyuda(
      'Incidencias',
      'Si algo anda mal en el gym (equipo roto, un problema '
      'con un cliente, lo que sea), repórtalo como '
      'incidencia con su descripción. El dueño las sigue '
      'y las marca resueltas; tú ves el estado de las '
      'tuyas.',
      icono: Icons.report_problem_rounded,
      color: AppColores.alerta,
    ),
    _SeccionAyuda(
      'Papelera',
      'Los clientes inactivos van a la papelera. Desde '
      'ahí puedes recuperarlos sin inscribirlos de nuevo. '
      'Eliminarlos definitivamente solo puede hacerlo '
      'el dueño.',
      icono: Icons.delete_outline_rounded,
      // F2F-12 (107-02): sin color salía gris «deshabilitada»:
      // lleva el neutro informativo de la casa.
      color: AppColores.infoOscuro,
    ),
    ]),
    _TemaAyuda('La app', [
    _SeccionAyuda(
      '¿Necesita internet?',
      'No para trabajar. Inscribes y cobras con normalidad '
      'en el gym; cuando tengas conexión, los datos se '
      'envían solos.',
      icono: Icons.signal_cellular_alt_rounded,
      color: AppColores.naranja,
    ),
    _SeccionAyuda(
      'Sincronización',
      '• La app sincroniza sola al abrirla y cuando hay '
      'cambios con conexión: sube lo tuyo y baja lo de '
      'los demás.\n'
      '• El botón de sincronizar del inicio muestra el '
      'estado (al día, sincronizando, esperando '
      'conexión) y tocándolo fuerzas una sincronización.\n'
      '• Si ves "N por subir", son tus cambios esperando '
      'conexión; no se pierden.\n'
      '• Las fotos suben después de los datos, para que '
      'un cobro nunca espere por una foto.',
      icono: Icons.sync_rounded,
      color: AppColores.info,
    ),
    ]),
    _TemaAyuda('Si algo falla', [
    _SeccionAyuda(
      'Problemas comunes',
      '• "Sin conexión": sigue trabajando, todo se guarda '
      'y sube después.\n'
      '• "Conexión muy lenta": ten paciencia, las fotos '
      'continúan donde quedaron.\n'
      '• "Error del servidor": reintenta luego; si sigue, '
      'avisa al dueño.\n'
      '• "Te saca al login": tu sesión venció, entra de '
      'nuevo.\n'
      '• "Un cliente no aparece": sincroniza manualmente '
      'desde el inicio.',
      // F2F-12 (107-02): problemas comunes es AVISO, no error.
      icono: Icons.warning_amber_rounded,
      color: AppColores.alerta,
    ),
    _SeccionAyuda(
      'Tu privacidad',
      'Con tu usuario ves tus cobros, tu turno y tu '
      'pendiente. El dueño ve los totales de todo el gym '
      'para llevar el control.',
      // F2F-12 (107-02): privacidad no es un error.
      icono: Icons.lock_rounded,
      color: AppColores.info,
    ),
    ]),
    // F3B-40: el contacto es su PROPIO grupo y va DESPUÉS de
    // todos los grupos operativos (antes vivía dentro de
    // «Si algo falla», mezclado con la operativa): la ayuda
    // se lee operativa → contacto → «Lo Nuevo» (que el build
    // añade al final como línea temporal).
    _TemaAyuda('Contacto', [
    _SeccionAyuda(
      'Contacto',
      '¿Dudas con la app? Escríbele al dueño por '
      'Telegram: ${AppConfig.telegramContacto}.',
      icono: Icons.phone_rounded,
      color: AppColores.exito,
    ),
    ]),
];

/// Una sección de Ayuda como dato.
class _SeccionAyuda {
  final String titulo;
  final String texto;
  final IconData icono;
  final Color? color;

  /// P-GES-72: sección de INSTRUCCIONES DE OPERAR — no se
  /// pinta a cuentas de solo lectura.
  final bool operativa;
  const _SeccionAyuda(this.titulo, this.texto,
      {required this.icono, this.color, this.operativa = false});
}

/// Un tema de Ayuda con sus secciones, en orden.
class _TemaAyuda {
  final String nombre;
  final List<_SeccionAyuda> secciones;
  const _TemaAyuda(this.nombre, this.secciones);
}

/// Pliegue del buscador de Ayuda: sin acentos
/// (mismo patrón que la búsqueda de la Guía).
String _sinAcentosAyuda(String s) {
  const mapa = {
    'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u',
    'ü': 'u', 'ñ': 'n',
  };
  var r = s.toLowerCase();
  mapa.forEach((k, v) => r = r.replaceAll(k, v));
  return r;
}

/// Encabezado de grupo temático.
class _Tema extends StatelessWidget {
  final String texto;
  const _Tema(this.texto, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        // F2F-12 (107-10): el TEMA pesa más que la sección
        // (antes ambos eran «subtitulo» y solo cambiaba el
        // color: no había jerarquía).
        child: Text(texto,
            style: AppTexto.subtitulo.copyWith(
                color: AppColores.textoNaranja(context),
                fontWeight: FontWeight.w800)),
      ),
    );
  }
}

class _Seccion extends StatelessWidget {
  final String titulo;
  final String texto;
  final IconData icono;
  final Color? color;
  // 1.30 (Oleada D6, UI130-21): al buscar, las
  // coincidencias nacen expandidas.
  final bool expandida;
  const _Seccion(this.titulo, this.texto,
      {super.key,
      required this.icono,
      this.color,
      this.expandida = false});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColores.textoSecundario(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppEspacio.sm),
      child: Tarjeta(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          initiallyExpanded: expandida,
          leading: CircleAvatar(
            backgroundColor: c.withValues(alpha: 0.15),
            child: Icon(icono, size: 20, color: c),
          ),
          title: Text(titulo,
              style: AppTexto.cuerpo
                  .copyWith(fontWeight: FontWeight.w600)),
          children: [
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(texto,
                    style: AppTexto.cuerpo
                        .copyWith(height: 1.4)),
              ),
            ),
            // F2F-12 (107-08): el contacto de Telegram se
            // puede COPIAR y ABRIR (antes era texto plano
            // interpolado: ni copiar ni tocar).
            if (titulo == 'Contacto')
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copiar'),
                      onPressed: () async {
                        await Clipboard.setData(const ClipboardData(
                            text: AppConfig.telegramContacto));
                        if (context.mounted) {
                          mostrarSnack(context,
                              'Contacto copiado: ${AppConfig.telegramContacto}',
                              significado: SignificadoChip.exito);
                        }
                      },
                    ),
                    const SizedBox(width: AppEspacio.sm),
                    TextButton.icon(
                      icon: const Icon(Icons.open_in_new_rounded,
                          size: 16),
                      label: const Text('Abrir en Telegram'),
                      onPressed: () => launchUrl(
                        Uri.parse(
                            'https://t.me/${AppConfig.telegramContacto.replaceAll('@', '')}'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
