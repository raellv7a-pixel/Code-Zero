# X Games

Launcher independente da Code-Zero. A interface QML/Qt Quick abre como toplevel Quickshell; o serviço Rust não é filho do runtime Style X nem depende dele. O [Design System da Style X](../../../docs/STYLE-X-DESIGN-SYSTEM.md) é a referência visual. A janela tem navegação lateral, cabeçalho contextual e conteúdo: a biblioteca não é uma página do Prism.

## Organização

| Caminho | Responsabilidade |
|---|---|
| `qml/shell.qml`, `Sidebar.qml`, `Overview.qml`, `Library.qml`, `GameDetail.qml` | Janela, navegação, acervo virtualizado, arte e estado de execução. |
| `qml/Management.qml`, `GameEditor.qml`, `UiButton.qml`, `UiField.qml` | Runners, prefixos, downloads, coleções e preferências; controles Qt Quick com papéis semânticos, foco e atalhos. |
| `qml/Appearance.qml`, `L.qml` | Adaptador Style X, utilitários `Tokens`/`Ink`/`I18n` de Ryoku.Ui e textos pt-BR. O app não escreve o tema nem importa `qs.modules.iris.*`. |
| `qml/Backend.qml` | Cliente da conexão local, aplicação de estados e feedback. Não lança jogo nem manipula sua instalação. |
| `backend/src/{main,runtime,catalog,steam,execution,runners}.rs` | RPC e ciclo de vida, pacote de dados SQLite, importação, supervisão e gerenciamento da camada de compatibilidade. |
| [`release/repo/xgames/PKGBUILD`](../../../release/repo/xgames/PKGBUILD) | Receita Arch separada, sem novas dependências para a Shell. Desktop Entry `dev.codezero.XGames.desktop` e ícone no tema hicolor dão acesso pelo catálogo e permitem fixação pelos mecanismos normais da Dock. |

## Dados e comunicação

`xgamesd start` verifica/inicia o serviço sob demanda. O serviço tem uma trava `flock` e um socket com acesso limitado ao UID da sessão, em `$XDG_RUNTIME_DIR/xgames/service.sock`. Um único processo escreve o catálogo. Ao fechar a janela, encerra-se o cliente; a supervisão permanece enquanto há jogos/operações. Sem clientes, partidas ou operações, o serviço encerra por inatividade. Reabrir a interface conecta ao serviço e consulta o estado atual. A separação de sessão não garante manter processos depois de logout, reinício do sistema, `kill -9` do serviço ou políticas externas que matem todo o cgroup.

Protocolo local **1**, JSON-RPC 2.0 em UTF-8, com uma mensagem por linha. Exemplo:

```json
{"jsonrpc":"2.0","id":1,"method":"settings.patch","params":{"settings":{"view":"list"}}}
```

`app.info` dá as versões; `app.state` dá biblioteca, coleções, sessões, runners, prefixos, tarefas e preferências. `app.changed` pede nova leitura; `sessions.changed` e `jobs.changed` entregam as listas alteradas sem polling em repouso. As famílias `game.*`, `library.*`, `collections.*`, `prefix.*`, `runners.*`, `settings.*`, `cache.*` e `fs.*` operam sobre dados nomeados. Erros usam o envelope JSON-RPC; não incluem o ambiente original ou credenciais por padrão. O CLI `xgamesd call MÉTODO JSON` fala o mesmo protocolo para diagnóstico e para os testes do Lab. Não exponha o socket a serviços de terceiros: o lançamento e scripts são ações deliberadas do usuário da própria sessão.

| Local XDG (subdiretório `xgames/`) | Conteúdo |
|---|---|
| Data | SQLite com migração por `PRAGMA user_version`, biblioteca, configuração, favoritos, coleções, histórico, artes personalizadas e runners/prefixos gerenciados. |
| Cache | Miniaturas regeneráveis da Steam; limpar não apaga arte personalizada, arquivos de jogos, prefixos ou runners. |
| State | Registros de execução e do serviço; diretórios gerenciados adicionais quando explicitamente escolhidos nas preferências. |
| Runtime | Socket e trava, efêmeros. |

As preferências estruturadas seguem o catálogo, não são regravadas por uma mudança visual. Remover um jogo retira sua entrada; não apaga arquivos, prefixo, jogos de outra coleção ou instalação Steam. IDs da Steam são estáveis. A importação lê o `libraryfolders.vdf` e os `appmanifest_*.acf`, admite raízes nativas, Flatpak acessível e diretórios configurados; dados ausentes não viram estatísticas. Bibliotecas desconectadas mantêm os títulos conhecidos e não são tratadas como instalações disponíveis.

## Métodos de execução

- **Steam:** o próprio cliente recebe `steam://rungameid/<appId>`; configurações de compatibilidade, DRM, Steam Input e autenticação permanecem no cliente. O estado *Em execução* exige evidência do App ID nos registros locais observáveis. Sem essa evidência, mostra *Encaminhado à Steam*, não tempo fictício. O botão de finalizar da Steam é usado no próprio cliente. Logs Steam não são um protocolo estável, sobretudo no Flatpak; a cobertura de observação é variável.
- **Nativo:** usa o arquivo executável selecionado e argumentos separados. O backend acompanha o processo e o grupo que criou; um jogo que se desanexe voluntariamente para outro grupo está fora dessa supervisão. Scripts nativos precisam de shebang e permissão de execução.
- **Wine:** executa pelo Wine escolhido, com `WINEPREFIX` individual. Quando disponível, há observação via `wineserver -w` da instalação correspondente. O X Games não executa `wineserver -k` em prefixos compartilhados. Evite executar simultaneamente o mesmo prefixo por launchers diferentes.
- **Proton (UMU):** executa `umu-run` com prefixo e `PROTONPATH` selecionados, conforme a [documentação oficial do UMU](https://github.com/Open-Wine-Components/umu-launcher#how-do-i-use-it). Não executa o Wine embutido do Proton diretamente. O UMU pode obter um runtime quando necessário; isso depende de rede e de permissões do sistema. Não há promessa de compatibilidade com DRM, anti-cheat, hardware, runtime de terceiros ou títulos específicos.


Para Wine, UMU e wrappers, a criação do processo inicial não confirma o jogo. Enquanto aguarda, o supervisor procura o executável no grupo do lançamento. Um título curto, que renomeie o processo ou que se desanexe pode terminar sem ser confirmado; nesse caso o log/resultado permanece disponível, mas o app não soma tempo de jogo.
O runner selecionado no jogo tem precedência, seguido da seleção compatível do prefixo e do padrão de um tipo compatível. GE-Proton usa a [fonte oficial](https://github.com/GloriousEggroll/proton-ge-custom/releases), HTTPS, digest/checksum disponível e instalação atômica sem substituir versão existente. O app só exclui arquivos de artefatos que gerencia, sob confirmação e sem jogos associados. Prefixos externos podem ser associados e desassociados sem exclusão. Os utilitários de configuração só são oferecidos por métodos compatíveis e não são instalados automaticamente.

### Argumentos, ambiente e scripts

Na edição, um argumento por linha e cada variável em `NOME=valor`. Separadores são convenção do formulário, não uma linha de shell. Espaços, acentos e metacaracteres permanecem no argumento original. Um executável ou hook é sempre um arquivo local escolhido; para comandos compostos, escolha explicitamente um script seu com interpretador declarado. Ferramentas opcionais (GameMode, MangoHud, Gamescope) são descobertas no `PATH`, não instaladas pelo app.

Ordem: validação → hook anterior → jogo/cliente → hook posterior conforme confirmação de execução. O diretório de trabalho é o escolhido ou o do executável quando aplicável; o ambiente parte da sessão, recebe as variáveis do usuário e do método. Falha no hook anterior impede o lançamento. O hook posterior roda após o término observado, inclusive se o jogo sair com erro; sem encerramento observável ou morte abrupta do backend, não há garantia de que ele rode. Hooks não entram no tempo de jogo. Os logs registram saídas do processo; quem escreve um script ou executável pode imprimir informações sensíveis. Não coloque segredos em scripts/argumentos e revise o log antes de compartilhar.

## Aparência e efeitos portáteis

A janela observa `$XDG_RUNTIME_DIR/code-zero-style-x-theme.json` e valida os 20 papéis v1 antes de aplicá-los. Fonte, densidade, escala, movimento reduzido, preset, Design, Look e esquema alteram a apresentação, não os dados nem o rascunho. A extensão opcional `material` informa vidro, intensidade do véu e do desfoque, contorno e placa de controles; os raios de tile/chip também são opcionais. O app usa níveis de superfície da Iris e curvas Effects/Spatial da Ryoku para transições e feedback. O v1 anterior continua válido: sem extensão, as placas são sólidas; sem snapshot, usa `Ryoku.Ui.Singletons.Tokens`. Durante uma falha transitória conserva a última leitura válida. O vidro do app desfoca somente a arte panorâmica da Visão geral e dos detalhes, com fallback sem desfoque em renderização por software. Não captura o desktop nem usa layer-shell.

`UiSurface`, `UiDialog`, `UiMenu`, `UiButton`, `UiField` e `UiText` adaptam padrões da Iris preservando a semântica Qt; `GameArt` limita decodificação e só monta o efeito nas artes em que ele é visível. Não constituem pacote `CodeZero.Ui`. Código novo GPL-3.0-or-later; reuso de `Ryoku.Ui` segue as [atribuições do repositório](../../../NOTICE). As artes importadas ficam locais; o app não depende de serviços externos de capas.

## Instalar pelo Prism

Quando o lote que contém `code-zero-app-x-games` estiver no [canal assinado](../../../docs/style-x-updates.md#aplicativos-nativos), abra **Prism › Atualizações**, verifique o plano e marque **X Games** em **Aplicativos nativos**. O pacote só entra na transação quando selecionado. O nome do aplicativo e os executáveis continuam `X Games`, `xgames` e `xgamesd`.

## Iniciar e verificar no Lab (sem instalar no host)

Do checkout, com DP-2 disponível, siga o [runbook](../../../docs/style-x-release-runbook.md#dp-2-prévia-do-código-e-do-pacote-exato). Num terminal inicie a composição isolada:

```bash
preview=release/repo/qa/style-x-preview.py
python3 "$preview" --workspace xgames run --upstream --desktop-lab --dual-output --language pt_BR
```

Em outro terminal, compile somente o X Games para a pasta do Lab e copie o executável/driver:

```bash
preview=release/repo/qa/style-x-preview.py
xlab() { python3 "$preview" --workspace xgames "$@"; }
scratch=$(xlab report | jq -r .scratch)
CARGO_TARGET_DIR="$scratch/cargo" cargo build --locked --manifest-path ryoku/apps/xgames/backend/Cargo.toml
install -m755 "$scratch/cargo/debug/xgamesd" "$scratch/xgamesd"
install -m644 tests/ui/xgames-lab.py "$scratch/xgames-lab.py"
home=$(dirname "$scratch")/home
install -Dm644 ryoku/apps/xgames/dev.codezero.XGames.desktop "$home/.local/share/applications/dev.codezero.XGames.desktop"
install -Dm644 ryoku/apps/xgames/qml/xgames.svg "$home/.local/share/icons/hicolor/scalable/apps/dev.codezero.XGames.svg"
xlab exec env XGAMES_ROOT=/checkout/ryoku/apps/xgames XGAMES_BACKEND=/preview/xgamesd /checkout/ryoku/apps/xgames/xgames
```

Para a prova de independência, feche a janela no Lab e execute `xlab exec python3 /preview/xgames-lab.py lifecycle`. O driver mantém a janela e o daemon no mesmo namespace de teste, fecha a janela pelo compositor, recarrega a Shell e verifica a mesma sessão na reabertura. No desktop normal o serviço é ativado automaticamente e independe do namespace de teste. `xlab exec python3 /preview/xgames-lab.py exercise` usa executáveis próprios, entradas marcadas como Lab e artes criadas localmente. `xlab exec python3 /preview/xgames-lab.py themes` enumera os temas disponíveis e grava capturas sob `$scratch/xgames-capturas/`. Os atalhos são `Ctrl+N` para adicionar, `Ctrl+E` para editar o jogo em foco, `Ctrl+F`/`Ctrl+K` para buscar e `Alt+←` para voltar.

`xlab exec python3 /preview/xgames-lab.py materials` verifica Liquid Glass, Frost, a opção sólida no mesmo tema e navegação com movimento reduzido. Usa apenas o Lab isolado.

O Lab padrão não tem rede externa nem acesso à biblioteca ou aos prefixos do host. Homologação de download pela fonte real, Steam autenticada e runtime UMU com um jogo licenciado exige um ambiente isolado com esses recursos. Não abra a Steam pessoal no host para provar esse fluxo. Para empacotar sem instalar, use `makepkg` na pasta da receita com as dependências já presentes; não use `makepkg -i` nem o publicador.

### Limites da homologação

- O código em análise usa o Style X do checkout `3af1ed3c`, com as mudanças locais preexistentes. No Lab do DP-2, a saída Wayland do teste era de 1766×994. O catálogo da sessão expôs 26 temas; AIRISU exige um Design adicional ausente. O pacote local foi gerado sem instalar no host.
- A prova de ciclo abrange fechamento/reabertura do X Games e `ryoku-shell reload`, não reboot, logout, recuperação após queda do daemon ou atualização de sistema. O ensaio Windows usa o `cmd.exe` distribuído pelo Wine, não um jogo comercial. A inicialização do primeiro prefixo apresentou o instalador opcional Wine Mono no Lab; essa janela foi dispensada sem instalar o componente.
- Testes Rust de Steam, UMU e GE-Proton cobrem importação ou composição do comando, reconhecimento dos eventos e integridade/extração, não execução autenticada da Steam, download externo ou uma partida via UMU. Esses cenários exigem homologação complementar. Também não equivalem a uma auditoria de leitor de tela, traduções de saídas de terceiros ou ausência de regressão em todos os outros aplicativos.
- Medição local em build debug: 32 respostas de `app.state` num acervo de seis entradas, mediana 1,781 ms e p95 1,976 ms. Não é medição de tempo de frame, memória, bateria nem biblioteca grande. O Lab reportou Quickshell compilado para Qt 6.12.0 em runtime Qt 6.12.1; não substitua a dependência instalada para testar o candidato.
