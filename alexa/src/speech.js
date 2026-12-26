/** Everything Alexa says. */
export const speech = {
  code: code => `Para conectar o Breeze, abra as configurações do Breeze no celular, toque em Alexa e digite este código: ` +
    `<say-as interpret-as="digits">${code}</say-as>. Repetindo: <say-as interpret-as="digits">${code}</say-as>.`,
  welcome: 'O que você quer ouvir? Diga, por exemplo: toca Marisa Monte.',
  help: 'Diga o nome de uma música ou de um artista. Por exemplo: toca Marisa Monte. O que você quer ouvir?',
  playing: (title, artist) => artist ? `Tocando ${escape(title)}, de ${escape(artist)}.` : `Tocando ${escape(title)}.`,
  nothing: query => `Não encontrei ${escape(query)} no Breeze.`,
  asleep: code => `O Breeze do celular não está conectado. Abra o Breeze e tente de novo. Se ele pedir um código, digite: ` +
    `<say-as interpret-as="digits">${code}</say-as>. Repetindo: <say-as interpret-as="digits">${code}</say-as>.`,
  slow: 'O Breeze demorou demais para responder. Tente de novo.',
  noResume: 'Não tem nenhuma música para continuar. O que você quer ouvir?',
  noNext: 'Ainda não tenho a próxima música. O que você quer ouvir?',
  unclear: 'Não entendi. Diga, por exemplo: toca Marisa Monte.',
  broken: 'Alguma coisa deu errado no Breeze. Tente de novo.',
};

export function escape(text) {
  return String(text).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
}
