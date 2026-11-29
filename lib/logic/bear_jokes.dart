import 'dart:math' as math;

/// Un chiste del oso: la pregunta y, un momentito después, el remate.
class BearJoke {
  final String setup;
  final String punch;
  const BearJoke(this.setup, this.punch);
}

/// Chistes de pan para el secreto del oso. Limpios, para toda la familia.
const bearJokes = <BearJoke>[
  BearJoke('¿Qué le dijo el pan al panadero?', '¡Me tienes muy horneado!'),
  BearJoke('¿Qué le dijo un pan a otro pan?', '¡Te presento a mi miga!'),
  BearJoke('¿Qué le dijo una dona a otra dona?', '¡Aro que sí!'),
  BearJoke('¿Por qué la dona fue al doctor?', 'Porque se sentía vacía por dentro.'),
  BearJoke('¿Qué le dijo el horno al pan?', '¡Estás que ardes!'),
  BearJoke('¿Qué hace un bolillo en la playa?', '¡Se tuesta!'),
  BearJoke('¿Cuál es el baile favorito del pan?', '¡La masa-rena!'),
  BearJoke('¿Por qué el panadero es tan buen amigo?', 'Porque está contigo en las buenas y en las masas.'),
  BearJoke('¿Por qué el pan nunca gana a las escondidas?', 'Porque lo encuentran por el olorcito.'),
  BearJoke('¿Cuál es el pan más chismoso?', 'El que anda de boca en boca.'),
  BearJoke('¿Por qué el pan nunca se pierde?', 'Porque sigue sus migajas.'),
  BearJoke('¿Qué dijo el oso cuando se comió todas las donas de la charola?', '¡Qué oso!'),
  BearJoke('No estoy gordito…', '…estoy esponjosito, como pan recién horneado. 🐻'),
  BearJoke('¿Por qué el pan siempre se levanta de buenas?', 'Por la levadura.'),
  BearJoke('¿Cuál es el colmo de un panadero?', 'Que todo le salga a medias… noches.'),
  BearJoke('Mi dieta va de maravilla: ya llevo tres días…', '…comiendo pan.'),
  BearJoke('¿Qué hace el pan los domingos?', '¡Se va a pan-sear!'),
  BearJoke('¿Cuál es el pan favorito de los fantasmas?', '¡El buuuñuelo!'),
  BearJoke('¿Por qué el croissant de jamón y queso nunca está triste?', 'Porque siempre va bien acompañado.'),
  BearJoke('¿Qué le dijo el café al chocolatín?', 'Sin ti, mis mañanas no tienen chiste.'),
  BearJoke('Doctor, doctor, creo que soy un pan.', 'Tranquilo, nomás necesita reposar… como la masa.'),
  BearJoke('¿Por qué el bolillo nunca gana la lotería?', 'Porque es muy salado.'),
  BearJoke('¿Qué le dijo la masa al panadero?', '¿Me amasas… o me amas?'),
  BearJoke(
      '¿Sabes por qué el oso de Panaderoso no hiberna?', 'Porque desde temprano huele a pan calientito.'),
];

/// Reparte los chistes al azar sin repetir hasta que salgan todos.
class JokeDeck {
  final List<BearJoke> _all;
  final math.Random _random;
  final _bag = <BearJoke>[];
  BearJoke? _last;

  JokeDeck({List<BearJoke> jokes = bearJokes, math.Random? random})
      : _all = jokes,
        _random = random ?? math.Random();

  BearJoke next() {
    if (_bag.isEmpty) {
      _bag
        ..addAll(_all)
        ..shuffle(_random);
      // Al revolver de nuevo, que no salga el mismo de hace rato.
      if (_bag.length > 1 && identical(_bag.last, _last)) {
        _bag.insert(0, _bag.removeLast());
      }
    }
    return _last = _bag.removeLast();
  }
}
