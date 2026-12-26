/** Everything Alexa says. */
export const speech = {
  code: code => `Para conectar o Breeze, abra as configurações do Breeze no celular, toque em Alexa e digite este código: ` +
    `<say-as interpret-as="digits">${code}</say-as>. Repetindo: <say-as interpret-as="digits">${code}</say-as>.`,
  welcome: 'O que você quer ouvir?',
  help: 'Diga o nome de uma música, de um artista, ou um tipo de música, como samba. O que você quer ouvir?',
  /** For a skill whose model does not take a name by itself. */
  example: ' Diga, por exemplo: toca Marisa Monte.',
  mix: name => `Tocando ${escape(name)}.`,
  playing: (title, artist) => artist ? `Tocando ${escape(title)}, de ${escape(artist)}.` : `Tocando ${escape(title)}.`,
  song: (title, artist) => artist ? `Esta é ${escape(title)}, de ${escape(artist)}.` : `Esta é ${escape(title)}.`,
  noSong: 'Não tem nenhuma música tocando. O que você quer ouvir?',
  nothing: query => `Não encontrei ${escape(query)} no Breeze. O que você quer ouvir?`,
  asleep: code => `O Breeze do celular não está conectado. Abra o Breeze e tente de novo. Se ele pedir um código, digite: ` +
    `<say-as interpret-as="digits">${code}</say-as>. Repetindo: <say-as interpret-as="digits">${code}</say-as>.`,
  slow: 'O Breeze demorou demais para responder. Tente de novo.',
  noResume: 'Não tem nenhuma música para continuar. O que você quer ouvir?',
  noNext: 'Ainda não tenho a próxima música. O que você quer ouvir?',
  unclear: 'Não entendi. Diga o nome de uma música, de um artista, ou um tipo de música.',
  broken: 'Alguma coisa deu errado no Breeze. Tente de novo.',
};

export function escape(text) {
  return String(text).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
}
