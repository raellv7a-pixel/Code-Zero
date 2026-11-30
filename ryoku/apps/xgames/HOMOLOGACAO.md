# X Games 0.1.0: evidências do Lab

**Status: candidato para avaliação, não fase aprovada.** Fonte Style X do checkout `3af1ed3c94665f1e62e764f004b027f3fa65ae25`, com alterações preexistentes. Lab `xgames` no DP-2, Wayland isolado `1766×994`, segunda saída headless `1920×1080`. A janela foi testada também a `680×530` lógicos. As entradas `[Lab]` foram criadas pelo driver com executáveis e imagens locais; nenhum jogo pessoal foi usado. Veja as [instruções de execução](README.md#iniciar-e-verificar-no-lab-sem-instalar-no-host).

## Evidências que passaram

| Superfície | Prova |
|---|---|
| Rust | `cargo test --locked --offline --manifest-path ryoku/apps/xgames/backend/Cargo.toml --bin xgamesd -- --test-threads=2`: 19 testes. Cobertura: catálogo e reabertura SQLite, Steam VDF/ACF/desmontagem, limpeza de cache, argumentos e hooks, confirmação de App ID/supervisão, wrappers e plano UMU, proteção de prefixos/runners, checksum e extração de arquivo. |
| Artefato local | `makepkg --nodeps --noconfirm`: `xgames-0.1.0-1-x86_64.pkg.tar.zst`, inspecionado com `bsdtar -tf`, sem instalação no host. `qmllint` Qt 6, `desktop-file-validate` e validação de sintaxe dos dois scripts e do driver também passaram. `gtk-launch` no Lab resultou em um único toplevel `dev.codezero.XGames`. |
| Biblioteca e execução | `xgames-lab.py exercise`: executável nativo, argumento com espaço/acento, variável, diretório de trabalho, hooks e histórico; favoritos e coleção via backend real. `cmd.exe` do Wine escreveu o marcador esperado no log de um prefixo gerenciado e encerrou. `lifecycle`: mesma sessão observada após fechar a janela, `ryoku-shell reload` e reabrir. |
| Aparência dinâmica | `xgames-lab.py themes`: 26 temas aplicáveis, chave da superfície e esquema conferidos no snapshot, seleção mantida e ação primária ≥4,5:1. Cinco Looks × claro/Ink/escuro e preferência de movimento reduzido. `Ctrl+E` abre o editor, que permanece aberto ao mudar de esquema; `Esc` fecha. O snapshot também mudou durante um jogo nativo sem alterar sua sessão. A abertura sem snapshot foi verificada com XDG separado. |
| Regressão da Shell | `style-x-app-menu.py geometry` passou nas duas saídas com a Dock visível. A primeira tentativa não satisfez a precondição de Dock em repouso (auto-ocultação); ela foi desativada apenas para o teste e restaurada depois. |
| Desempenho | `app.state` em build debug, 32 amostras e seis jogos: mediana 1,781 ms, p95 1,976 ms. É latência local de resposta, não medição de FPS, memória, biblioteca grande ou impacto durante um jogo pesado. |

O catálogo contém iRiS, Liquid Glass, Frost, Obsidian, Aurora, Terminal, Neo Tokyo, Afterglow, Y2K, Faded Light, Film Burn, Grain Orb, Polaroid, Twilight, Daybreak, Horizon, Monolith, Sakura, Meadow, Unit-01, Magical Girl, Spirit Forest, Signal, iNiR Theme, Lume e Adaptive. AIRISU requer o Design adicional, ausente no Lab.

## Checklist do Design System nesta homologação

| Critério | Evidência ou limite |
|---|---|
| Infraestrutura compartilhada | Snapshot v1 validado, `Tokens`/`Ink`/`I18n` reutilizados; produtor e consumidores anteriores inalterados. |
| Compatibilidade com estilos | 26 temas acessíveis e 15 combinações de Look/esquema exercitados; não cobre Designs externos ausentes. |
| Atualização dinâmica | Jogo selecionado, editor aberto e sessão nativa preservados. Não demonstrada durante download real. |
| Componentes gráficos reutilizados | `Ryoku.Ui.FileDialogHost`, tokens, contraste e localização Ryoku; Qt Quick Controls para foco/semântica, sem módulo `CodeZero.Ui` nem cópia dos singletons privados. |
| Movimento reutilizado | Curva Effects Ryoku, tempo de reveal e redução do snapshot; não há morph do chassi. |
| Materiais e superfícies | Papéis opacos, níveis de superfície, contornos e fallback de arte. Vidro, shaders do Field e layer-shell não portados. |
| Tipografia e iconografia | Fontes e escala do snapshot, marca própria e controles com rótulos. Sem verificação de todas as fontes/ícones de terceiros. |
| Hierarquia clara | Capturas da Visão geral, Biblioteca, detalhes, configurações, runners e prefixos permanecem em `scratch/xgames-capturas`. Aguarda avaliação visual do usuário. |
| Organização das funcionalidades | Sidebar com acervo/gerenciamento/recentes e conteúdo contextual; comparação pixel a pixel com o esboço não realizada (esboço gráfico indisponível). |
| Sem estilo fixo incompatível | Alternância de papéis e contraste da ação primária aferidos; isso não certifica todos os pares ou cada arquivo de arte externo. |
| Dimensões e escala | Janela regular e compacta testadas, incluindo sidebar compacta; não cobre matriz completa de DPI/escala e fontes muito grandes. |
| Navegação e acessibilidade | Teclado para edição e cancelamento observados e foco visível nas capturas. O Lab não ofereceu barramento AT-SPI para homologar leitor de tela. |
| Português brasileiro | Capturas e fluxos principais em pt-BR. Saídas de executáveis e diagnósticos técnicos de dependências podem vir no idioma original; revisão integral dessa matriz não concluída. |
| Desempenho | Teste local curto efetuado; avaliação de memória, tempo de frame e acervo grande depende de homologação complementar. |
| Identidade da família | Capturas escuras/claras e estilos alternados, sem estilo separado. Aguarda feedback visual. |
| Shell indisponível | Instância gráfica com XDG separado conectada ao serviço e funcional sem snapshot; fallback do kit aplicado. |

## Aceite complementar

Não considerar concluídos: Steam autenticada (nativa/Flatpak), jogo Windows real via GE-Proton/UMU, download/cancelamento na fonte oficial, ampla matriz de acessibilidade, desempenho de execução sob carga e varredura de regressão de X-Music, X-IA e RyoStore. O Lab padrão não tem rede externa nem biblioteca Steam autenticada; o primeiro ensaio Wine mostrou o diálogo de Wine Mono, descartado sem instalação. Use outra sessão isolada e jogo licenciado para a verificação complementar. Não publique pacote, atualização ou versão antes de aprovação.
