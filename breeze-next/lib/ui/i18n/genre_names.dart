import '../../src/lyrics.dart' show foldAccents;
import 'i18n.dart';

/// Genres and moods in Portuguese, by their plain English name. Apart from the
/// other texts: "Country" is a kind of music here, and a place there.
const _portuguese = <String, String>{
  'chill': 'Relaxar',
  'chillout': 'Chillout',
  'christmas': 'Natal',
  'commute': 'No caminho',
  'energize': 'Energia',
  'energise': 'Energia',
  'feel good': 'Alto astral',
  'focus': 'Foco',
  'gaming': 'Games',
  'party': 'Festa',
  'romance': 'Romance',
  'sad': 'Tristes',
  'sleep': 'Dormir',
  'workout': 'Treino',
  'african': 'Africana',
  'arabic': 'Árabe',
  'bollywood and indian': 'Bollywood e indiana',
  'brazilian funk': 'Funk brasileiro',
  'brazilian pop': 'Pop brasileiro',
  'brazilian rap and trap': 'Rap e trap brasileiros',
  'brazilian rock': 'Rock nacional',
  'christian and gospel': 'Gospel e cristã',
  'classical': 'Clássica',
  'classic rock': 'Rock clássico',
  'country': 'Country',
  'dance and electronic': 'Dance e eletrônica',
  'electronic': 'Eletrônica',
  'decades': 'Décadas',
  'family': 'Família',
  'folk and acoustic': 'Folk e acústico',
  'acoustic': 'Acústico',
  'indie and alternative': 'Indie e alternativo',
  'latin': 'Latina',
  'r&b and soul': 'R&B e soul',
  'reggae and caribbean': 'Reggae e caribenha',
  'samba and pagode': 'Samba e pagode',
  'mpb and pagode': 'MPB e pagode',
  'seasonal': 'Datas especiais',
  'soundtracks and musicals': 'Trilhas sonoras e musicais',
  'news': 'Notícias',
  'talk': 'Conversa',
  'sports': 'Esportes',
  'hits': 'Sucessos',
  'oldies': 'Antigas',
  '80s': 'Anos 80',
  '90s': 'Anos 90',
};

/// A genre or mood in the language of the app. Names that are the same in
/// both, and new ones, stay as they come.
String genreName(String english) => currentLanguage != 'pt-BR'
    ? english
    : _portuguese[foldAccents(english)
              .toLowerCase()
              .replaceAll(' & ', ' and ')
              .replaceAll(RegExp('[-\u2010\u2011 ]+'), ' ')
              .trim()] ??
          english;
