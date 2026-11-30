// SPDX-License-Identifier: GPL-3.0-or-later
pragma Singleton
import QtQuick
import Ryoku.Ui.Singletons

QtObject {
    readonly property bool portuguese: I18n.lang.toLowerCase().replace('-', '_').startsWith('pt')

    function t(english: string, portugueseText: string): string {
        return portuguese ? portugueseText : I18n.tr(english);
    }

    function source(key: string): string {
        return key === 'steam' ? 'Steam' : t('Manual', 'Manual');
    }

    function platform(key: string): string {
        return key === 'windows' ? 'Windows' : key === 'linux' ? 'Linux' : t('Not identified', 'Não identificada');
    }

    function method(key: string): string {
        switch (key) {
        case 'steam': return 'Steam';
        case 'umu': return 'Proton (UMU)';
        case 'wine': return 'Wine';
        default: return t('Native Linux', 'Nativo do Linux');
        }
    }

    function time(seconds: real): string {
        if (!(seconds > 0)) return '—';
        const minutes = Math.floor(seconds / 60);
        if (!minutes) return t('Less than 1 min', 'Menos de 1 min');
        if (minutes < 60) return t('%1 min', '%1 min').arg(minutes);
        return t('%1 h %2 min', '%1 h %2 min').arg(Math.floor(minutes / 60)).arg(minutes % 60);
    }

    function date(seconds: real): string {
        return seconds > 0 ? new Date(seconds * 1000).toLocaleDateString(Qt.locale(I18n.lang), Locale.ShortFormat) : '—';
    }

    function fileUrl(path: string): url {
        if (!path.startsWith('/')) return '';
        return 'file://' + path.split('/').map(encodeURIComponent).join('/');
    }

    function state(game: var, session: var): string {
        switch (session?.state) {
        case 'starting': return t('Starting', 'Iniciando');
        case 'running': return t('Running', 'Em execução');
        case 'stopping': return t('Stopping', 'Encerrando');
        case 'handedOff': return t('Opened in Steam', 'Encaminhado à Steam');
        case 'error': return t('Launch failed', 'Erro de execução');
        default:
            if (game?.installed) return t('Ready to play', 'Pronto para jogar');
            return game?.source === 'steam' ? t('Not installed', 'Não instalado') : t('Unavailable', 'Indisponível');
        }
    }

    function error(message: string): string {
        if (!portuguese) return I18n.tr(message);
        switch (message) {
        case 'Connection to X Games was lost': return 'A conexão com o serviço do X Games foi interrompida.';
        case 'The X Games service could not be started': return 'Não foi possível iniciar o serviço do X Games. Consulte o registro do serviço.';
        case 'This game already has an active session':
        case 'A game is already being started or is running': return 'O jogo já está iniciando ou em execução.';
        case 'This game has no active session': return 'Este jogo não tem uma sessão ativa.';
        case 'The game is already finishing': return 'O jogo já está sendo encerrado.';
        case 'This operation is unavailable while a game is running': return 'Esta operação não está disponível durante uma partida.';
        case 'Game not found': return 'Jogo não encontrado.';
        case 'Collection not found': return 'Coleção não encontrada.';
        case 'Prefix not found': return 'Prefixo não encontrado.';
        case 'A collection with that name already exists': return 'Já existe uma coleção com esse nome.';
        case 'Choose a game executable': return 'Escolha o executável do jogo.';
        case 'Enter a game name': return 'Informe o nome do jogo.';
        case 'Enter a collection name': return 'Informe o nome da coleção.';
        case 'Enter a prefix name': return 'Informe o nome do prefixo.';
        case 'Choose an absolute filesystem path':
        case 'Choose an absolute filesystem path without relative components': return 'Escolha um caminho absoluto, sem partes relativas.';
        case 'The selected file is missing or does not have the required permissions': return 'O arquivo selecionado não existe ou não tem as permissões necessárias.';
        case 'The game executable is missing or is not an executable absolute file': return 'O caminho do jogo não aponta para um arquivo executável acessível.';
        case 'The Windows game executable is missing or is not an absolute file': return 'O executável do jogo para Windows não foi encontrado no caminho informado.';
        case 'The working directory is missing or is not an absolute directory': return 'Escolha uma pasta de trabalho existente pelo caminho absoluto.';
        case 'The folder is not available': return 'A pasta não está disponível.';
        case 'The file manager could not open this folder': return 'O gerenciador de arquivos não conseguiu abrir essa pasta.';
        case 'Invalid environment variable name': return 'Nome de variável de ambiente inválido.';
        case 'Invalid environment variable value': return 'Valor de variável de ambiente inválido.';
        case 'Invalid launch argument': return 'Um dos argumentos de inicialização é inválido.';
        case 'Choose a readable JPEG, PNG, or WebP image within the artwork size limit': return 'Escolha uma imagem JPEG, PNG ou WebP legível, dentro do limite de tamanho.';
        case 'Unsupported artwork format': return 'Formato de imagem não aceito.';
        case 'Invalid artwork file': return 'O arquivo de imagem é inválido.';
        case 'Pre-launch script must be an executable absolute file': return 'Escolha o script anterior pelo caminho absoluto de um arquivo executável.';
        case 'Post-exit script must be an executable absolute file': return 'Escolha o script posterior pelo caminho absoluto de um arquivo executável.';
        case 'Install this game in Steam before launching it': return 'Instale o jogo no cliente Steam antes de iniciá-lo.';
        case 'The native Steam client was not found': return 'O cliente Steam nativo não foi encontrado.';
        case 'Flatpak was not found; the Flatpak Steam client cannot be opened': return 'O Flatpak não foi encontrado; não foi possível abrir essa instalação da Steam.';
        case 'Could not open Steam': return 'Não foi possível abrir o cliente Steam.';
        case 'Steam owns launch arguments, environment variables, and wrappers; configure them in Steam and clear them in X Games': return 'Configure os argumentos, as variáveis e as ferramentas de execução no cliente Steam.';
        case 'Wine was not found; choose an installed Wine runner':
        case 'Wine is unavailable; install Wine or choose a Proton runner': return 'O Wine não foi encontrado. Selecione um runner compatível que já esteja instalado.';
        case 'umu-run was not found; install UMU or choose a different launch method': return 'O umu-run não foi encontrado. Instale o UMU ou escolha outro método de execução.';
        case 'The selected Wine runner has no executable Wine program': return 'O runner selecionado não tem um executável Wine válido.';
        case 'The selected Proton runner has no executable proton entry point': return 'O runner selecionado não tem um executável Proton válido.';
        case 'The selected Wine or Proton runner is not available': return 'O runner Wine ou Proton selecionado não está disponível.';
        case 'The selected compatibility prefix is not accessible': return 'Não foi possível acessar o prefixo selecionado.';
        case 'The selected runner failed to initialize the prefix; check its dependencies': return 'O runner não conseguiu inicializar o prefixo. Confira as dependências instaladas.';
        case 'Prefix initialization timed out; if using UMU, install its runtime and try again': return 'A inicialização do prefixo excedeu o tempo limite. Para UMU, confirme se o runtime está instalado.';
        case 'The prefix directory already exists; add it as an external prefix instead': return 'Essa pasta já existe. Vincule-a como prefixo externo.';
        case 'Only a managed prefix can be deleted from disk': return 'Apenas prefixos gerenciados pelo X Games podem ser excluídos do disco.';
        case 'The prefix is used by a game': return 'Há um jogo associado a este prefixo.';
        case 'The runner is used by a game, a prefix, or the default runner preference': return 'Este runner está associado a um jogo, prefixo ou à preferência de runner padrão.';
        case 'Only GE-Proton runners installed by X Games can be removed': return 'Só é possível excluir versões do GE-Proton instaladas pelo X Games.';
        case 'Choose the Wine or Proton runner used by this prefix before opening Wine configuration': return 'Selecione o runner Wine ou Proton do prefixo antes de abrir a configuração.';
        case 'Wine configuration is already open for this prefix': return 'A configuração do Wine já está aberta para este prefixo.';
        case 'This Wine prefix is already in use. Close the other Wine programs or choose a separate prefix.': return 'Este prefixo já está em uso. Feche os outros programas Wine ou escolha um prefixo separado.';
        case 'A Wine configuration utility is using this runner': return 'Uma janela de configuração do Wine está usando este runner.';
        case 'Could not reach the official GE-Proton release API': return 'Não foi possível consultar a fonte oficial do GE-Proton. Confira sua conexão.';
        case 'Could not reach the official GE-Proton download': return 'Não foi possível baixar da fonte oficial do GE-Proton. Confira sua conexão.';
        case 'GitHub denied or rate-limited the release request; try again later': return 'O GitHub limitou ou recusou a consulta. Tente novamente mais tarde.';
        case 'No compatible GE-Proton archive is available for this system': return 'Esta versão não publicou um arquivo GE-Proton compatível com o sistema.';
        case 'Could not extract a safe GE-Proton archive': return 'Não foi possível extrair o arquivo GE-Proton com segurança.';
        case 'Wait for the current GE-Proton download or cancel it first': return 'Aguarde ou cancele o download atual do GE-Proton antes de iniciar outro.';
        case 'This download can no longer be cancelled': return 'O download já passou da etapa em que é possível cancelar.';
        case 'Cannot write the GE-Proton archive; check available space': return 'Não foi possível gravar o arquivo GE-Proton. Confira o espaço livre.';
        case 'Download cancelled': return 'Download cancelado.';
        default: return 'Não foi possível concluir a operação. Detalhe técnico: %1'.arg(message);
        }
    }
}
