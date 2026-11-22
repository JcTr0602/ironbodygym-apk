// DEMO DE IDENTIFICACIÓN — carril 139_principal_dueno_136 (2026-11-22).
//
// NO es código de producción: esta entrada alternativa abre la app de
// la 1.36 (árbol integra-136 @ 61c5ada) con una sesión local de DUEÑO
// falsa (Supabase apuntando a una URL muerta: nada sale del teléfono)
// y el espejo sembrado con un día de gym DE MUESTRA, para capturar la
// pantalla principal de dueño tal como la componía el código de la
// 1.36. La pantalla capturada es la real del árbol (HomeScreen); los
// datos son inventados. Vive solo en este worktree histórico.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'localdb.dart';
import 'tiempo.dart';
import 'ui/diseno.dart';
import 'ui/home.dart';

String _jwtDeMentira(String email) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000aa',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
  });
  return '$header.$payload.firma-de-mentira';
}

/// Sesión local de dueño: la receta de los tests del propio árbol
/// (test/fase4_mostrador_test.dart, `_fijarSesionDueno`): el alias
/// «jctr0602» vale como dueño por nombre y el telegram_id del
/// app_metadata coincide con el del dueño.
Future<void> _fijarSesionDueno() async {
  final sesion = jsonEncode({
    'access_token': _jwtDeMentira('jctr0602@ironbody.gym'),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000aa',
      'aud': 'authenticated',
      'email': 'jctr0602@ironbody.gym',
      'app_metadata': {'telegram_id': 735772141, 'provider': 'email'},
      'user_metadata': {'nombre': 'Jctr0602', 'telegram_id': 735772141},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Un día de gym plausible, calculado contra la fecha habanera del
/// momento de la corrida: dinero cobrado hoy en efectivo y por
/// transferencia, efectivo de dos entrenadores sin entregar, clientes
/// que vencen hoy, atrasados, un cumpleaños hoy, pagos de la semana
/// para las barras de la Zona 3 y pagos del mes para «Pagaron el mes».
Future<void> _sembrarDiaDeMuestra() async {
  final hoy = ahoraHabana();
  final base = DateTime(hoy.year, hoy.month, hoy.day);
  String d(int delta) => _iso(base.add(Duration(days: delta)));
  String primeroDelMes(int dia) => _iso(DateTime(hoy.year, hoy.month, dia));

  final db = LocalDb.instance;
  await db.db;
  var seq = 5000;

  Future<void> cli(int id, Map<String, dynamic> m) => db.upsertMirror(
      'clientes', id, {'id': id, 'estado': 'activo', ...m}, seq++);
  Future<void> pag(int id, Map<String, dynamic> m) => db.upsertMirror(
      'pagos',
      id,
      {'id': id, 'anulado': 0, 'concepto': 'mensualidad', ...m},
      seq++);

  const nombres = [
    'Ariel Sosa Peña', 'Beatriz Lima Ortiz', 'Carlos Ruiz Vega',
    'Daniela Mora Cruz', 'Ernesto Paz León', 'Fernanda Gil Ríos',
    'Gustavo Peña Soto', 'Hilda Marín López', 'Iván Torres Gil',
    'Julia Cabrera Paz', 'Kevin Duarte Sol', 'Laura Nieto Mar',
    'Mario Fuentes Rey', 'Nora Castillo Gil', 'Oscar Padrón León',
    'Paula Herrera Mora', 'Ramón Iglesias Paz', 'Sara Montes Ruiz',
    'Tomás Aguilar Gil', 'Úrsula Vázquez León', 'Víctor Serra Paz',
    'Wendy Castro Mora', 'Xavier Lombillo Gil', 'Yanet Prieto Sol',
    'Zoraida Milanés Rey', 'Alberto Quintana Paz', 'Brenda Suárez Gil',
    'César Domínguez León', 'Diana Ferrer Mora', 'Emilio Roque Paz',
    'Fabiola Núñez Gil', 'Gerardo Pino Soto', 'Hortensia Lago Marín',
    'Ignacio Vera Cruz', 'Josefina Abreu Paz', 'Leandro Cordero Gil',
    'Mireya Santana León', 'Norberto Justiz Mora', 'Ofelia Ravelo Paz',
    'Pablo Mendieta Gil',
  ];

  // Padrón de muestra: 40 activos.
  for (var i = 0; i < nombres.length; i++) {
    final id = 101 + i;
    await cli(id, {
      'nombre': nombres[i],
      'telefono': '53${(21000000 + id * 137) % 90000000 + 10000000}',
      'fecha_inscripcion': '2025-0${1 + (i % 9)}-1${i % 9 + 1}',
      'pagado_hasta': d(4 + (i * 7) % 25),
    });
  }
  // Dos vencen hoy.
  await cli(101, {'pagado_hasta': d(0)});
  await cli(102, {'pagado_hasta': d(0)});
  // Atrasados de 1 a 30 días y uno de más de 30.
  await cli(103, {'pagado_hasta': d(-3)});
  await cli(104, {'pagado_hasta': d(-7)});
  await cli(105, {'pagado_hasta': d(-12)});
  await cli(106, {'pagado_hasta': d(-20)});
  await cli(107, {'pagado_hasta': d(-45)});
  // Cumpleaños hoy (nació un día como hoy hace 27 años).
  await cli(108, {
    'pagado_hasta': d(15),
    'fecha_nacimiento': _iso(DateTime(hoy.year - 27, hoy.month, hoy.day)),
  });
  // Una Cuenta a la Casa (nunca vence ni entra en cobros).
  await cli(109, {'pagado_hasta': null, 'cuenta_casa': 1});
  // Dos inscripciones de este mes.
  await cli(110, {'fecha_inscripcion': d(-5), 'pagado_hasta': d(25)});
  await cli(111, {'fecha_inscripcion': d(-12), 'pagado_hasta': d(18)});

  // Cobros de HOY: 11 500 en total (6 500 en mano · 5 000 en cuenta).
  // Por recoger: 4 500 (el efectivo de los dos entrenadores).
  await pag(9001, {
    'cliente_id': 110, 'fecha': d(0), 'monto': 2000, 'metodo': 'efectivo',
    'telegram_user_id': 111222, 'registrado_por': 'Duany', 'entregado': 0,
    'op_uuid': 'demo136-9001',
  });
  await pag(9002, {
    'cliente_id': 111, 'fecha': d(0), 'monto': 2500, 'metodo': 'efectivo',
    'telegram_user_id': 333444, 'registrado_por': 'Gabriel', 'entregado': 0,
    'op_uuid': 'demo136-9002',
  });
  await pag(9003, {
    'cliente_id': 112, 'fecha': d(0), 'monto': 2000, 'metodo': 'efectivo',
    'telegram_user_id': 735772141, 'registrado_por': 'Jctr0602',
    'entregado': 0, 'op_uuid': 'demo136-9003',
  });
  await pag(9004, {
    'cliente_id': 113, 'fecha': d(0), 'monto': 5000,
    'metodo': 'transferencia', 'telegram_user_id': 735772141,
    'registrado_por': 'Jctr0602', 'entregado': 1, 'op_uuid': 'demo136-9004',
  });

  // La semana (ayer y hacia atrás): las barras de la Zona 3.
  const semana = [2000, 4000, 2000, 6000, 2000, 3000];
  for (var i = 0; i < semana.length; i++) {
    await pag(9101 + i, {
      'cliente_id': 114 + i,
      'fecha': d(-1 - i),
      'monto': semana[i],
      'metodo': i.isEven ? 'efectivo' : 'transferencia',
      'telegram_user_id': 735772141,
      'registrado_por': 'Jctr0602',
      'entregado': 1,
      'op_uuid': 'demo136-${9101 + i}',
    });
  }

  // El resto del mes en curso: «Pagaron el mes» con cuerpo.
  for (var i = 0; i < 22; i++) {
    await pag(9201 + i, {
      'cliente_id': 114 + (i % 24),
      'fecha': primeroDelMes(1 + (i * 13) % 15),
      'monto': 2000,
      'metodo': i.isEven ? 'transferencia' : 'efectivo',
      'telegram_user_id': 735772141,
      'registrado_por': 'Jctr0602',
      'entregado': 1,
      'op_uuid': 'demo136-${9201 + i}',
    });
  }

  // Frescura de sync de mentira: la línea de contexto enseña
  // «act. HH:MM» como en un teléfono sincronizado.
  await db.setMeta('ultimo_sincronizado', isoHabana(ahoraHabana()));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  await _fijarSesionDueno();
  await _sembrarDiaDeMuestra();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTema.tacticoOscuro(),
    home: const HomeScreen(),
  ));
}
