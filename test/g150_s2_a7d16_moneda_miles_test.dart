// 1.50 (A7d-16): CampoMoneda/FormateadorMoneda acepta el
// patrón de miles completo (grupos de 3) y el mixto con
// decimal; el valor lo decide parseMonedaMiles. Antes
// teclear «3.000» se quedaba en «3.00» (factor 1000).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

TextEditingValue teclear(String previo, String nuevo) {
  const f = FormateadorMoneda();
  return f.formatEditUpdate(
    TextEditingValue(
        text: previo,
        selection: TextSelection.collapsed(offset: previo.length)),
    TextEditingValue(
        text: nuevo,
        selection: TextSelection.collapsed(offset: nuevo.length)),
  );
}

String teclearTodo(String objetivo) {
  var actual = '';
  for (var i = 0; i < objetivo.length; i++) {
    actual = teclear(actual, objetivo.substring(0, i + 1)).text;
  }
  return actual;
}

void main() {
  group('A7d-16 · tecleo con separador de miles', () {
    test('«3.000» entra entero, dígito a dígito (no se queda en «3.00»)', () {
      expect(teclearTodo('3.000'), '3.000');
      expect(parseMonedaMiles(teclearTodo('3.000')), 3000);
    });

    test('miles repetidos «1.234.567» entran y valen 1234567', () {
      expect(teclearTodo('1.234.567'), '1.234.567');
      expect(parseMonedaMiles('1.234.567'), 1234567);
    });

    test('mixto «3.000,50» entra y vale 3000.50', () {
      final texto = teclearTodo('3.000,50');
      // La coma se normaliza a punto (P-GES-91, 1:1).
      expect(texto, '3.000.50');
      expect(parseMonedaMiles(texto), 3000.50);
      expect(parseMonedaMiles('3.000,50'), 3000.50);
    });

    test('decimales simples siguen como antes', () {
      expect(teclearTodo('3.5'), '3.5');
      expect(parseMonedaMiles('3.5'), 3.5);
      expect(teclearTodo('3000.75'), '3000.75');
      expect(parseMonedaMiles('3000.75'), 3000.75);
      expect(parseMonedaMiles('12.500'), 12500);
    });

    test('decimales siempre ≤2: el tercer decimal se rechaza', () {
      expect(teclear('3000.75', '3000.750').text, '3000.75');
      expect(teclear('3.000,50', '3.000,500').text, '3.000,50');
    });

    test('un cuarto dígito de grupo de miles se rechaza', () {
      expect(teclear('3.000', '3.0000').text, '3.000');
    });

    test('formas raras no entran ni parsean como miles', () {
      expect(FormateadorMoneda.esTecleoValido('3.0.5'), isFalse);
      expect(FormateadorMoneda.esTecleoValido('12a'), isFalse);
      expect(FormateadorMoneda.esTecleoValido('3.0000'), isFalse);
    });
  });
}
