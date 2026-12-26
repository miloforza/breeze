/// Live radio, song links, credits, chapters, scrobbling, smart downloads and
/// moving covers.
const extrasPortuguese = <String, String>{
  // Links, credits and chapters
  'Copy link': 'Copiar link',
  'Share': 'Compartilhar',
  'Scan to open this song': 'Escaneie para abrir esta música',
  'Scan with your phone to open this song.':
      'Escaneie com o celular para abrir esta música.',
  'Credits': 'Créditos',
  'No credits for this version.': 'Sem créditos para esta versão.',
  'Written by': 'Composição',
  'Produced by': 'Produção',
  'Label': 'Gravadora',
  'Released': 'Lançamento',
  'Also on it': 'Também participam',
  'Chapters': 'Capítulos',
  'No chapters here.': 'Sem capítulos aqui.',
  // Alexa
  'Ask an Echo for a song': 'Peça uma música a um Echo',
  'Say “Alexa, abre minha vitrola” and type the code it tells you.':
      'Diga “Alexa, abre minha vitrola” e digite o código que ela falar.',
  'Code': 'Código',
  'That code is wrong or too old. Ask Alexa for a new one.':
      'Esse código está errado ou venceu. Peça um novo à Alexa.',
  'Could not reach the Alexa server. Try again.':
      'Não foi possível falar com o servidor da Alexa. Tente de novo.',
  'Ready. You can leave Breeze and turn the screen off.':
      'Pronto. Você pode sair do Breeze e apagar a tela.',
  'Android may still cut Breeze off to save battery.':
      'O Android ainda pode desligar o Breeze para economizar bateria.',
  'Let Breeze run in the background': 'Deixar o Breeze rodar em segundo plano',
  'This phone has two more switches. Turn on Autostart for Breeze, and set its battery saver to “No restrictions”.':
      'Este celular tem mais dois ajustes. Ative o Início automático para o Breeze e deixe a economia de bateria dele em “Sem restrições”.',
  'Autostart': 'Início automático',
  'Battery saver': 'Economia de bateria',
  'Why Breeze closed before': 'Por que o Breeze fechou antes',
  'Connecting to Alexa…': 'Conectando à Alexa…',
  'Another Breeze was paired with this Alexa.':
      'Outro Breeze foi conectado a esta Alexa.',
  // Animated covers
  'Animated covers': 'Capas animadas',
  'Some albums have a cover that moves, shown in the big player. The song’s name is looked up on Apple Music, and each clip takes about 2 MB once.':
      'Alguns álbuns têm uma capa que se move, mostrada no player grande. O nome da música é procurado no Apple Music, e cada clipe usa cerca de 2 MB uma vez.',
  'Moves the covers of some albums. Uses more memory; best left off on a small TV box.':
      'Anima as capas de alguns álbuns. Usa mais memória; melhor deixar desligado em uma TV box simples.',
  // Last.fm and ListenBrainz
  'Connections': 'Conexões',
  'Scrobbling adds every song you play to your own listening history on these sites. Radio, podcasts and recitations are left out.':
      'O scrobbling adiciona cada música que você ouve ao seu histórico nesses sites. Rádio, podcasts e recitações ficam de fora.',
  'Adds the songs you play to your listening history there.':
      'Adiciona as músicas que você ouve ao seu histórico lá.',
  'Not connected.': 'Não conectado.',
  'Connected as {name}': 'Conectado como {name}',
  '{count} waiting to be sent': '{count} aguardando envio',
  'Connected to {service}': 'Conectado ao {service}',
  'Connect': 'Conectar',
  'Connect again': 'Conectar de novo',
  'Connect it again.': 'Conecte de novo.',
  'Disconnect': 'Desconectar',
  'User token': 'Token de usuário',
  'Create a key': 'Criar uma chave',
  'Open ListenBrainz settings': 'Abrir ajustes do ListenBrainz',
  'Copy your user token from your ListenBrainz settings and paste it here.':
      'Copie seu token de usuário nos ajustes do ListenBrainz e cole aqui.',
  'Last.fm gives everyone a free API key. Create one, then paste its key and secret here.':
      'O Last.fm dá uma chave de API grátis a todos. Crie uma e cole aqui a chave e o segredo.',
  'Last.fm opens in your browser and asks whether Breeze may add what you play.':
      'O Last.fm abre no navegador e pergunta se o Breeze pode adicionar o que você ouve.',
  'Say yes to Breeze on the Last.fm page. This closes by itself.':
      'Autorize o Breeze na página do Last.fm. Isto fecha sozinho.',
  'Scan it and say yes to Breeze. This closes by itself.':
      'Escaneie e autorize o Breeze. Isto fecha sozinho.',
  'Scan to open the Last.fm page': 'Escaneie para abrir a página do Last.fm',
  'Open the page again': 'Abrir a página de novo',
  'That took too long. Try again.': 'Demorou demais. Tente de novo.',
  'Kept in this device’s password store, never in a plain file.':
      'Guardado no cofre de senhas do aparelho, nunca em um arquivo comum.',
  'This device has no safe place for passwords right now, so Breeze did not save it.':
      'Este aparelho não tem um cofre de senhas disponível agora, então o Breeze não salvou.',
  'That does not look like a token.': 'Isso não parece um token.',
  'ListenBrainz does not know that token.':
      'O ListenBrainz não reconhece esse token.',
  'A key and a secret have 32 letters and digits each.':
      'A chave e o segredo têm 32 letras e números cada.',
  'Last.fm wants you to connect again.':
      'O Last.fm pede para conectar de novo.',
  'Last.fm does not accept that key and secret.':
      'O Last.fm não aceita essa chave e esse segredo.',
  'Could not reach it right now.': 'Não foi possível conectar agora.',
  'It was not accepted.': 'Não foi aceito.',
  'Could not open your browser.': 'Não foi possível abrir o navegador.',
  // Smart Downloads
  'Smart Downloads': 'Downloads inteligentes',
  'Smart': 'Inteligente',
  'Keep': 'Manter',
  'Keeps songs you liked lately or play often offline. Your own downloads are never removed.':
      'Guarda offline as músicas curtidas há pouco ou que você ouve muito. Os downloads que você fez nunca são removidos.',
  'Remove “{name}” from downloads?': 'Remover “{name}” dos downloads?',
  'Room for Smart Downloads': 'Espaço para downloads inteligentes',
  'Smart Downloads use {size}': 'Downloads inteligentes ocupam {size}',
  'Kept offline until you remove it.': 'Guardada offline até você remover.',
  // Live radio
  'Radio': 'Rádio',
  'Live radio': 'Rádio ao vivo',
  'Live': 'Ao vivo',
  'LIVE': 'AO VIVO',
  'Worldwide': 'Mundo todo',
  'Top stations worldwide': 'Rádios mais ouvidas do mundo',
  'Top stations in {country}': 'Rádios mais ouvidas: {country}',
  'Stations named “{name}”': 'Rádios com o nome “{name}”',
  'Search radio stations': 'Buscar rádios',
  'Search live radio for “{name}”': 'Buscar “{name}” nas rádios ao vivo',
  'Add a stream address': 'Adicionar endereço de rádio',
  'Paste the address of a live stream: MP3, AAC, OGG or M3U8.':
      'Cole o endereço de uma transmissão ao vivo: MP3, AAC, OGG ou M3U8.',
  'Name (optional)': 'Nome (opcional)',
  'Play and save': 'Tocar e salvar',
  'Enter a stream address.': 'Digite o endereço da transmissão.',
  'This is not a stream address.': 'Este endereço de rádio não é válido.',
  'Android only plays streams that start with https://.':
      'O Android só toca transmissões que começam com https://.',
  'Country': 'País',
  'Filter stations': 'Filtrar estações',
  'Your stations': 'Suas rádios',
  'Top in {country}': 'Mais ouvidas: {country}',
  'Top worldwide': 'Mais ouvidas no mundo',
  'By genre': 'Por gênero',
  'See all': 'Ver todas',
  'Genre': 'Gênero',
  'Genres': 'Gêneros',
  'All genres': 'Todos os gêneros',
  'Favorites': 'Favoritas',
  'Add to favorites': 'Adicionar às favoritas',
  'Remove from favorites': 'Remover das favoritas',
  'No stations found.': 'Nenhuma rádio encontrada.',
  'Could not reach the radio directory.':
      'Não foi possível acessar a lista de rádios.',
  'No connection to the radio directory. These are from last time.':
      'Sem conexão com a lista de rádios. Estas são da última vez.',
  'Not available for live radio.': 'Não disponível na rádio ao vivo.',
  'Live radio does not work in Breeze Together.':
      'A rádio ao vivo não funciona no Brisar Juntos.',
  'Live radio plays on this device only.':
      'A rádio ao vivo toca só neste aparelho.',
  'News': 'Notícias',
  'Talk': 'Conversa',
  'Sports': 'Esportes',
  'Hits': 'Sucessos',
  'Classic rock': 'Rock clássico',
  'Electronic': 'Eletrônica',
  'Classical': 'Clássica',
  'Oldies': 'Antigas',
  '80s': 'Anos 80',
  '90s': 'Anos 90',
  // Music region
  'Puts what is popular there on Home.':
      'Mostra no Início o que faz sucesso lá.',
  'Popular in {country}': 'Em alta · {country}',
  'Top artists in {country}': 'Artistas em alta · {country}',
  'Egypt': 'Egito',
  'Iceland': 'Islândia',
  'Luxembourg': 'Luxemburgo',
  'Malaysia': 'Malásia',
  'Nicaragua': 'Nicarágua',
  'Panama': 'Panamá',
  'Saudi Arabia': 'Arábia Saudita',
  'Singapore': 'Singapura',
  'Tanzania': 'Tanzânia',
  'Vietnam': 'Vietnã',
  'Zimbabwe': 'Zimbábue',
  'Brazil': 'Brasil',
  'Australia': 'Austrália',
  'Austria': 'Áustria',
  'Belgium': 'Bélgica',
  'Bolivia': 'Bolívia',
  'Bosnia and Herzegovina': 'Bósnia e Herzegovina',
  'Bulgaria': 'Bulgária',
  'Canada': 'Canadá',
  'Colombia': 'Colômbia',
  'Croatia': 'Croácia',
  'Czechia': 'Tchéquia',
  'Denmark': 'Dinamarca',
  'Dominican Republic': 'República Dominicana',
  'Ecuador': 'Equador',
  'Estonia': 'Estônia',
  'Finland': 'Finlândia',
  'France': 'França',
  'Germany': 'Alemanha',
  'Ghana': 'Gana',
  'Greece': 'Grécia',
  'Hungary': 'Hungria',
  'India': 'Índia',
  'Indonesia': 'Indonésia',
  'Ireland': 'Irlanda',
  'Italy': 'Itália',
  'Japan': 'Japão',
  'Kenya': 'Quênia',
  'Latvia': 'Letônia',
  'Lebanon': 'Líbano',
  'Lithuania': 'Lituânia',
  'Mexico': 'México',
  'Morocco': 'Marrocos',
  'Netherlands': 'Países Baixos',
  'New Zealand': 'Nova Zelândia',
  'Nigeria': 'Nigéria',
  'Norway': 'Noruega',
  'Paraguay': 'Paraguai',
  'Philippines': 'Filipinas',
  'Poland': 'Polônia',
  'Romania': 'Romênia',
  'Russia': 'Rússia',
  'Serbia': 'Sérvia',
  'Slovakia': 'Eslováquia',
  'Slovenia': 'Eslovênia',
  'South Africa': 'África do Sul',
  'South Korea': 'Coreia do Sul',
  'Spain': 'Espanha',
  'Sweden': 'Suécia',
  'Switzerland': 'Suíça',
  'Thailand': 'Tailândia',
  'Türkiye': 'Turquia',
  'Ukraine': 'Ucrânia',
  'United Arab Emirates': 'Emirados Árabes Unidos',
  'United Kingdom': 'Reino Unido',
  'United States': 'Estados Unidos',
  'Uruguay': 'Uruguai',

  // The Anime page.
  'Openings': 'Aberturas',
  'Endings': 'Encerramentos',
  'Iconic songs': 'Músicas marcantes',
  'Hidden gems': 'Joias escondidas',
  'Anime playlists': 'Playlists de anime',
  // Suggestions, clearing, the queue
  'Show all': 'Mostrar todos',
  'The genres and artists you picked.':
      'Os gêneros e artistas que você escolheu.',
  'Genres and artists to hear more of.':
      'Gêneros e artistas que você quer ouvir mais.',
  'Off: suggestions are songs you have not played yet.':
      'Desativado: as sugestões são músicas que você ainda não tocou.',
  'Bossa nova': 'Bossa nova',
  'Forró': 'Forró',
  'Drag to change the order': 'Arraste para mudar a ordem',
  'Shuffle and repeat': 'Aleatório e repetição',
  // iPhone
  'AirPlay and Bluetooth': 'AirPlay e Bluetooth',
  'Point the camera at the Breeze Together QR code':
      'Aponte a câmera para o QR code do Brisar Juntos',
  'Point the camera at the sign-in QR code':
      'Aponte a câmera para o QR code de login',
  'Allow the camera for Breeze in iPhone Settings.':
      'Permita a câmera para o Breeze nos Ajustes do iPhone.',
  'Could not open the camera.': 'Não foi possível abrir a câmera.',
  'Set an iPhone passcode first.': 'Defina primeiro um código no iPhone.',
  // Account window and Settings
  'Sign in on a TV or another device': 'Entrar em uma TV ou outro dispositivo',
  'App language and music region': 'Idioma do app e região da música',
  'Check for updates or report a problem':
      'Buscar atualizações ou relatar um problema',
  'Choose one to sign it out.': 'Escolha um para desconectá-lo.',
  'Open the sign-in on the TV or other device, then scan or type the code it shows.':
      'Abra a tela de entrar na TV ou no outro dispositivo e escaneie ou digite o código que aparecer.',
  'Open the sign-in on the TV or other device, then type the code it shows.':
      'Abra a tela de entrar na TV ou no outro dispositivo e digite o código que aparecer.',
  'Type the 6 characters the other device shows.':
      'Digite os 6 caracteres que aparecem no outro dispositivo.',
  'Could not reach Breeze Cloud. Try again.':
      'Não foi possível acessar o Breeze Cloud. Tente de novo.',
  'Device code': 'Código do dispositivo',
  'Device name': 'Nome do dispositivo',
  'Devices, backup codes, password and sync':
      'Dispositivos, códigos de backup, senha e sincronização',
  'Lock-screen player and permissions':
      'Player na tela de bloqueio e permissões',
  'Offline music and the space it takes':
      'Música offline e o espaço que ela ocupa',
  'Online now': 'Online agora',
  'Quality, crossfade and blocked artists':
      'Qualidade, crossfade e artistas bloqueados',
  'Remove photo': 'Remover foto',
  'Rename': 'Renomear',
  'Save your library to a file, or restore it':
      'Salve sua biblioteca em um arquivo, ou restaure',
  'Security': 'Segurança',
  'See where you are signed in.': 'Veja onde você está conectado.',
  'Share what you play with other services':
      'Compartilhe o que você ouve com outros serviços',
  'Sign out this device': 'Desconectar este dispositivo',
  'Sign out {name}?': 'Desconectar {name}?',
  'Sign out {name}? It needs your password or a code to come back.':
      'Desconectar {name}? Para voltar, ele vai precisar da sua senha ou de um código.',
  'Signed in': 'Conectado',
  'You choose if your other devices stay signed in.':
      'Você escolhe se seus outros dispositivos continuam conectados.',
  'Sign out my other devices': 'Desconectar meus outros dispositivos',
  'Leave this on if someone else may know your password.':
      'Deixe ligado se outra pessoa puder saber sua senha.',
  'Password changed. Your other devices stay signed in.':
      'Senha alterada. Seus outros dispositivos continuam conectados.',
  'Theme, colors and glass': 'Tema, cores e vidro',
  'They let you back in if you forget your password.':
      'Com eles você volta a entrar se esquecer a senha.',
  'This device was signed out of Breeze Cloud.':
      'Este dispositivo foi desconectado do Breeze Cloud.',
  'Unnamed device': 'Dispositivo sem nome',
  'Used in the last hour': 'Usado na última hora',
  'Used {count} hour ago': 'Usado há {count} hora',
  'Used {count} hours ago': 'Usado há {count} horas',
  'Used {count} day ago': 'Usado há {count} dia',
  'Used {count} days ago': 'Usado há {count} dias',
  'What’s new and supporting Breeze': 'Novidades e como apoiar o Breeze',
  'Word by word, romanization and translation':
      'Palavra por palavra, romanização e tradução',
  'Your devices': 'Seus dispositivos',
  'Continue where you stopped': 'Continue de onde parou',
  'Verse {number}': 'Versículo {number}',
  'This picture is only on this device.':
      'Esta foto está só neste dispositivo.',
  'Use on all my devices': 'Usar em todos os meus dispositivos',
  'Your interests and what Breeze learns':
      'Seus interesses e o que o Breeze aprende',
  'Your picture shows on all your devices.':
      'Sua foto aparece em todos os seus dispositivos.',
  'Place your picture': 'Posicione sua foto',
  'Pick a picture under 5 MB.': 'Escolha uma foto com menos de 5 MB.',
  '{name} is signed out.': '{name} foi desconectado.',
  'The player and menus are see-through glass. Hard to read? Make them less clear.':
      'O player e os menus são de vidro transparente. Difícil de ler? Deixe menos transparente.',
  'Adjust': 'Ajustar',
  'Your current codes aren’t saved on this device. Make new ones to see them here.':
      'Seus códigos atuais não estão salvos neste aparelho. Crie novos para vê-los aqui.',
  'Unlock to make new backup codes':
      'Desbloqueie para criar novos códigos de backup',
  'Your Breeze password': 'Sua senha do Breeze',
  'Type your Breeze password to see your codes or make new ones. New codes replace the old ones.':
      'Digite sua senha do Breeze para ver seus códigos ou criar novos. Os novos substituem os antigos.',
  'Keep a copy somewhere else too, like your password manager. If you forget your password, Breeze can’t open them for you.':
      'Guarde uma cópia em outro lugar também, como seu gerenciador de senhas. Se esquecer a senha, o Breeze não consegue abri-los para você.',
  'Save as file': 'Salvar como arquivo',
  'This device could not keep a copy, so these are shown only once. Save them now.':
      'Este aparelho não conseguiu guardar uma cópia, então eles só aparecem uma vez. Salve agora.',
  'Sign in on another device?': 'Entrar em outro dispositivo?',
  'Check that the other device shows this code:':
      'Confira se o outro dispositivo mostra este código:',
  'It will be signed in to your account, {name}. Only approve a device that is in front of you.':
      'Ele vai entrar na sua conta, {name}. Só autorize um dispositivo que esteja na sua frente.',
  '{name} is signed in.': '{name} entrou na sua conta.',
  'Sign in here first, then you can approve the other device.':
      'Entre aqui primeiro, depois você pode autorizar o outro dispositivo.',
  'Not available': 'Indisponível',
  'Skipped {title}. It could not be played right now.':
      '{title} foi pulada. Não deu para tocar agora.',
  'This could not be played right now. Try again later.':
      'Não deu para tocar agora. Tente de novo mais tarde.',
  'No connection. Playing your next download.':
      'Sem conexão. Tocando seu próximo download.',
  'No connection. Try again when you are back online.':
      'Sem conexão. Tente de novo quando voltar a internet.',
  'Skipped {title}. YouTube doesn’t let Breeze play it.':
      '{title} foi pulada. O YouTube não deixa o Breeze tocá-la.',
  'YouTube doesn’t let Breeze play this one. Try another version.':
      'O YouTube não deixa o Breeze tocar esta. Tente outra versão.',
  'App icon': 'Ícone do app',
  'Glass': 'Vidro',
  'No results': 'Nenhum resultado',
  'Shown on all your devices and in Breeze Together. You can change it once every 30 days.':
      'Aparece em todos os seus dispositivos e no Breeze Together. Você pode mudar uma vez a cada 30 dias.',
  'Your account could not take this name.': 'Sua conta não aceitou este nome.',
  'Your account name can change once every 30 days. For now, the new one shows only on this device.':
      'O nome da conta só pode mudar uma vez a cada 30 dias. Por enquanto, o novo aparece só neste dispositivo.',
  'Classic': 'Clássico',
  'Night': 'Noite',
  'With dark Home Screen icons, iOS shows a darker version of the one you pick.':
      'Com os ícones escuros na Tela de Início, o iOS mostra uma versão mais escura do ícone escolhido.',
  'Could not change the icon. Try again.':
      'Não foi possível trocar o ícone. Tente de novo.',
  'Read': 'Ler',
  'Follow along, word by word': 'Acompanhe palavra por palavra',
  'On YouTube, to read at your own pace': 'No YouTube, para ler no seu ritmo',
  'Show Arabic': 'Mostrar árabe',
  'Follow the romanized line': 'Acompanhar a linha romanizada',
  'Back to the current verse': 'Voltar ao versículo atual',
  'Which surah is this?': 'Qual surata é esta?',
  'Start this from the Quran page to read along.':
      'Abra pela página do Alcorão para acompanhar a leitura.',
  'The verse times could not be loaded. You can still read along.':
      'Não deu para carregar os tempos dos versículos. Você ainda pode ler.',
  'Part of the text could not be loaded. Check your connection.':
      'Não deu para carregar parte do texto. Verifique sua conexão.',
  'Arabic text and romanization: Tanzil Project, tanzil.net':
      'Texto em árabe e romanização: Tanzil Project, tanzil.net',
  'Arabic text: Tanzil Project, tanzil.net':
      'Texto em árabe: Tanzil Project, tanzil.net',
  'Translation: {name}, from QuranEnc.com{version}':
      'Tradução: {name}, de QuranEnc.com{version}',
  'Recitation and timing: mp3quran.net. The timing is made automatically and can be wrong.':
      'Recitação e tempos: mp3quran.net. Os tempos são gerados automaticamente e podem ter erros.',
};
