/**
 * What someone answered to "o que você quer ouvir?". Alexa hands over the whole sentence then,
 * also when it was no song: {query}, or {intent} as if Alexa had understood the command herself.
 */
export function understand(said) {
  const words = plain(said);
  for (const [intent, pattern] of commands) if (pattern.test(words)) return {intent};
  // "Toca Marisa Monte" is as good an answer as "Marisa Monte".
  const query = said.trim().replace(lead, '').replace(/^(a|uma) (música|musica|canção) (?!de |do |da )/i, '');
  return {query};
}

const lead = new RegExp('^(?:alexa,? )?(?:agora )?(?:' +
  '(?:eu )?(?:quero|queria|quer|vou|gostaria de) (?:ouvir|escutar|que toque) |' +
  '(?:troca|trocar|muda|mudar) (?:pra|para) |' +
  '(?:pode )?(?:tocar?|toque|botar?|bote|colocar?|coloque|põe|poe|pôr|ponha|procurar?|procure) ' +
  '(?:(?:pra|para) (?:mim|tocar) )?)(?=\\S)', 'i');

const commands = [
  ['AMAZON.StopIntent', /^(para|pare|parar|pausa|pausar|chega|cancela|cancelar|sair|sai|fecha|fechar|desliga|desligar|nada|nao|deixa|deixa pra la|tchau)$/],
  ['AMAZON.NextIntent', /^((a )?proxima( musica)?|pula|pular|pula essa|passa|passar)$/],
  ['AMAZON.PreviousIntent', /^((a )?(musica )?anterior|voltar)$/],
  ['AMAZON.ResumeIntent', /^(continua|continuar|continue)$/],
  ['AMAZON.HelpIntent', /^(ajuda|me ajuda|socorro)$/],
  ['PairIntent', /^(conectar?|parear)( (o )?(celular|app|aplicativo|breeze))?( de novo)?$|^((eu )?(me da|qual e|preciso|quero) (d?o |d?e um |um )?|um |o )?codigo( novo| de seis digitos.*)?$/],
  ['SongIntent', /^(qual (e )?(o )?|me (diz|fala) (o )?|o )?nome d(a|essa|esta) (musica|cancao)( .*)?$|^(que|qual) (e )?(essa |esta |a )?(musica|cancao)( e)?( essa| esta)?( tocando)?$|^quem (e que )?(ta |esta )?(canta|cantando)( (essa|esta) musica| isso| agora)?$|^de quem e (essa|esta) musica$|^(o )?que (e que )?(ta|esta) tocando$/],
  ['SoundTest', /^(teste|testar) (de |do |o )?som$/],
  ['LaunchRequest', /^(abre|abrir|abra) (a |o )?(minha vitrola|vitrola|breeze)$|^(minha )?vitrola$|^(tenta |tente |tentar )?de novo$|^(pronto|abri|ja abri)$/],
];

const plain = text => text.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '')
  .replace(/[^\p{L}\p{N}]+/gu, ' ').trim().replace(/^alexa /, '');
