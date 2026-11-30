# Design System da Code-Zero: Style X

Referência para projetar, implementar e homologar novos aplicativos. Os requisitos deste manual definem o que **novos aplicativos** devem cumprir; o inventário registra o que **já existe**. Uma lacuna em um aplicativo atual não é autorização para alterá-lo nem precedente para reproduzi-la.

| Fonte examinada | Revisão e escopo |
|---|---|
| Code-Zero, checkout local | `3af1ed3c94665f1e62e764f004b027f3fa65ae25` (`code-zero/shell`, receita do piloto `2.33.87-22`), mais os arquivos de trabalho presentes durante a inspeção. A árvore tinha mudanças preexistentes; não é um snapshot reproduzível só pelo SHA. |
| Code-Zero, publicação | [`6c7c663430c7c8073f26b0064f4c2d88096330ea`](https://github.com/raellv7a-pixel/Code-Zero/commit/6c7c663430c7c8073f26b0064f4c2d88096330ea), pré-release [`code-zero-1.0.6-2`](https://github.com/raellv7a-pixel/Code-Zero/releases/tag/code-zero-1.0.6-2), piloto `2.33.87-23`. O [commit anterior `5236cb00`](https://github.com/raellv7a-pixel/Code-Zero/commit/5236cb001d92664fb90c75b8780d7233ea992431) entregou o Menu de Aplicativos em `1.0.6-1`; `-2` não mudou essa UI. O Menu no worktree não pertence ao HEAD local acima. |
| iNiR | [`8b5f92a763f02a39f9081675cca7abef5f6832f8`](https://github.com/snowarch/iNiR/tree/8b5f92a763f02a39f9081675cca7abef5f6832f8), 3.1.2, base de runtime. |
| iRiS | [`d3808141bf8eb714961bded9304d9392557692c4`](https://github.com/snowarch/inir-hub/tree/d3808141bf8eb714961bded9304d9392557692c4/families/iris), família 2.33.87 em `families/iris/` do inir-hub. |

Leitura de código, manifestos, patches, histórico e artefatos já existentes. Nenhum aplicativo, shell, compositor ou Lab foi iniciado para esta análise. Nas referências, **R** = [`ryoku/ui/`](../ryoku/ui/), **X** = [`ryoku/shell/quickshell/inir/port/`](../ryoku/shell/quickshell/inir/port/), **I** = `families/iris/` no pin do inir-hub e **N** = raiz do iNiR no seu pin. Números de linha referem-se a essas fontes, não às linhas geradas no payload. `d` indica `IrisStyle.density`, não a escala do compositor.

## 1. Filosofia visual da Code-Zero

A Style X é a fonte da identidade visual; o trabalho do aplicativo determina sua composição. Preserve papéis semânticos, proporções, hierarquia, material, ritmo de interação e continuidade. Não transforme um gerenciador de arquivos na Ilha, nem um player no Prism. Um mesmo comando deve ter o mesmo significado visual e acessível em tecnologias diferentes, mesmo que o controle subjacente seja QML num aplicativo e HTML em outro.

A interface permanece legível sem papel de parede, blur, shaders, animações ou Shell. O tema personaliza a apresentação; não muda a rota inicial, apaga estado, altera a ordem semântica de ações ou decide se uma função existe.

## 2. Arquitetura do Design System

**Há um sistema visual em produção, mas não um único kit universal.** A gramática mais completa está na família iRiS; há uma biblioteca QML de base Ryoku e uma ponte externa mais estreita. Um `qmldir` privado não implica API pública.

| Camada | Responsabilidade e fronteira |
|---|---|
| iNiR | `N/modules/common/Appearance.qml`, `services/ThemeService.qml`, `services/MaterialThemeLoader.qml` e `services/Lume.qml`: paleta global, fonte, movimento, análise do fundo e leitura de wallpaper. `modules/common/widgets/` fornece controles Qt/Quickshell com `Appearance` e, às vezes, `Config`/`SettingsSearchRegistry`. |
| iRiS | `I/style/IrisStyle.qml` resolve papéis, material e movimento; `IrisDesign.qml` veste tokens e partes declarativas; `IrisWashi.qml` chama o solver. `I/components/` é o kit da família; `prism/` tem neutros, controles e estado de Settings próprios. `field/` e `frame/` pertencem ao chassi da Shell. |
| Ryoku | `R/qmldir` e `R/Singletons/qmldir`: `Ryoku.Ui` e `Ryoku.Ui.Singletons`, tokens, primitivas, controles e integrações. Não apontam para `IrisStyle`. `Ryoku.PluginKit` tem `Theme/Config/Motion/Scheme` e um kit pequeno para a ABI comunitária; não é um alias de `Ryoku.Ui` nem um cliente do snapshot. |
| Port Code-Zero | `X/` contém adaptadores e novas superfícies: Prism organizado por tarefa, Mídia, Vitais, Clima, trilho da Ilha, Notificações, Menu e ponte de aparência. [`assemble-style-x.sh`](../release/repo/assemble-style-x.sh) extrai os dois objetos Git, instala iRiS em `modules/iris` e o port em `ryokuPort`, aplica patches (incluindo Órbita) e recompila o Field. |
| Aplicativos | X-Music: Quickshell/QML, cliente de Ryotunes com overlay Code-Zero. X-IA: Svelte 5/CSS, WebKitGTK ou navegador local, com daemon Go do Hashin. Ambos leem aparência resolvida. RyoStore: Quickshell/QML e Go, interfaces da Ryoku e `Tokens`, sem leitura direta do snapshot confirmada. Igualdade de cor não implica compartilhar componentes ou lógica de negócio. |

O [piloto](../release/repo/style-x-pilot/PKGBUILD) é pacote opcional, no canal observado para Hyprland x86_64, com runtime separado em `/opt/ryoku/style-x`. Não confundir com Style-X embutido, preview ou o equivalente upstream em Niri. Compare fonte, montagem e pacote antes de atribuir uma API a todos os modos; [estilos da barra](barstyles.md) distingue esses caminhos.

## 3. Temas e estilos

| Nível | O que muda | Fonte |
|---|---|---|
| Tema iRiS | Bundle de opções: cor, esquema, papel, textura, vidro, borda, forma, movimento e às vezes layout da barra ou design dos widgets. O modo **só cores** tem whitelist própria e mantém geometria/movimento. Aplicar o bundle completo restaura opções pertencentes ao tema que ele não fixa. ID, estado modificado, temas locais e catálogo são separados. O port preserva `iris.bar.openingPage` e `iris.controlCenter.opens` e inclui o bundle de rim na lista aplicável. | `I/settings/IrisThemes.qml:17–120,240–539`; montador `727–778`. |
| Preset iRiS | `iris`, `soft`, `crisp`, `round`, `angular`, `contrast`, `night`: multiplicadores de forma, tinta e preenchimento, não o ID de tema curado. | `I/style/IrisStyle.qml`, `presets` / `presetName`. |
| Design | Anatomia declarativa: cor e roles, tipo e arquivos de fonte, ladder de raios/shape, glass/texture/edge, motion, look/widget traits, partes `islandFace`, `insignia`, `preview`. `IrisDesign.worn()` dá precedência ao token do Design sobre preferência explícita e default, sem reescrever a preferência; roles fixos entram depois do solver. | `I/style/IrisDesign.qml`, `I/designs/design.schema.json`. |
| Look | `apple`, `nothing`, `synth`, `gel`, `prism`: linguagem de seleção, placas, tipo e feedback; `lookOf(item)` procura `irisPlace` nos ancestrais. Overrides de Ilha, Dock, Controle, Settings, Spotlight, Órbita, lock, widgets, notificações e OSD. Nothing volta a Apple sob `followTheme` ou Anime. | `I/style/IrisStyle.qml:344–470`; `I/settings/IrisOptions.qml:780–799`. |
| Esquema | `auto`, `dark`, `ink`, `light`. Auto usa `Appearance.m3colors.darkmode`, exceto `iris-ink` → Ink. Design pode limitar esquemas; o primeiro permitido é fallback. O booleano interno `light` inclui Ink. `followTheme` muda o material/acento quando a paleta global não é Auto, com precedência para pigmentos de Design. | `I/style/IrisStyle.qml:310–343`. |
| Paleta global / estilo global iNiR | A paleta fornece sementes; não define o Look iRiS. O outro eixo `globalStyle` comporta `material`, `cards`, `aurora`, `inir`, `angel`, `regalia`, `zzz`, `cookie`, `editorial`. | `N/modules/common/{Appearance,ThemePresets}.qml`. |

**27 temas curados** (`I/settings/IrisThemes.qml:289–539`, IDs de código):

| Família de opções | Temas |
|---|---|
| Base, vidro e contraste | iRiS (`iris`, defaults); Liquid Glass (`liquid-glass`, vidro de wallpaper, `round/liquid`); Frost (`frost`, graphite, vidro e barra cheia); Obsidian (`obsidian`, black, angular e snap); Aurora (`aurora`, papel/acento do wallpaper); Terminal (`terminal`, sólido, angular, sem sombra); Neo Tokyo (`neo-tokyo`, midnight, vidro e ciano/magenta). |
| Luz e pintura | Afterglow (`afterglow`, grade `dusk`, opaco), Y2K (`y2k`, grade `cyber`), Faded Light (`faded-light`, Leak `prism/lens`), Film Burn (`film-burn`, `ember/burn`), Grain Orb (`grain-orb`, `orchid/orbs`), Polaroid (`polaroid`, `polaroid/beam`). |
| Papel, borda e geometria | Twilight (`twilight`, midnight/vidro, menu bar), Daybreak (`daybreak`, graphite/vidro, menu bar), Horizon (`horizon`, opaco e faixa cheia), Monolith (`monolith`, sem rim/aura), Sakura (`sakura`, rosa, vidro e round), Meadow (`meadow`, quente/orgânico), AIRISU (`airisu`, forma angular e widgets instrument no bundle; o Design homônimo pode sobrescrever a anatomia). |
| Pigmento e comportamento | Unit-01 (`unit-01`, midnight/violeta e contraste), Magical Girl (`magical-girl`, rosa/dourado), Spirit Forest (`spirit-forest`, verde/âmbar), Signal (`signal`, acento amarelo e figuras fortes), iNiR Theme (`inir`, segue papel/pigmento global), Lume (`lume`, wallpaper e widgets transparentes), Adaptive (`adaptive`, Mood 80%, wallpaper/vidro). |

O Design base `iris` vem na família. `airisu` e `prism` estão no catálogo do Hub como Designs instaláveis; AIRISU fixa pigmentos, fonte de números/títulos e motion `tuned`; Prism fixa papéis por esquema, escala de raios, recusa vidro e usa `snap`. O **Prism de Settings**, o Look `prism`, o Design `prism` e o design de widgets `prism` são quatro coisas diferentes. Temas instaláveis como Paper Lantern e Tidepool não aumentam a contagem de temas curados; não há inventário fechado de conteúdo de terceiros.

Temas locais são diferenças em `${Directories.shellConfig}/iris/themes`, com `{iris:"theme",version:1,id,name,author,description,values}`; a base também lê o legado `iris:"look"`. Temas que dependem de Design só aparecem com ele conhecido. `applyColours()` não troca a paleta global `appearance.theme`. As opções disponíveis pela UI não são automaticamente serializadas: a autoridade é a lista de caminhos em `IrisThemes.qml:17–132,238–243`.

**Paletas globais** (`N/modules/common/ThemePresets.qml:30–598`, do catálogo da base, não todas expostas pelo seletor rápido):

| Faixa | IDs |
|---|---|
| 32–126 | `auto`, `custom`, `angel`, `angel-light`, `regalia`, `regalia-ivory`, `catppuccin-mocha`, `catppuccin-latte`, `iris-ink`, `material-black` |
| 134–246 | `gruvbox-material`, `nord`, `kanagawa`, `kanagawa-dragon`, `samurai`, `tokyo-night`, `sakura`, `zen-garden`, `everforest`, `ayu`, `catppuccin-macchiato` |
| 257–365 | `matrix`, `one-dark`, `gruvbox-dark`, `crush-charm`, `catppuccin-frappe`, `dracula`, `solarized-dark`, `monokai-pro`, `rose-pine`, `synthwave84` |
| 377–480 | `nightowl`, `cobalt2`, `github-dark`, `vercel`, `zenburn`, `mercury`, `flexoki`, `cursor`, `material-ocean`, `palenight` |
| 491–584 | `osaka-jade`, `monokai`, `vesper`, `orng`, `lucent-orng`, `fields-of-the-shire`, `fields-of-the-shire-light`, `vitesse-dark`, `vitesse-light` |

O seletor rápido de iRiS (`I/settings/IrisOptions.qml:619–657`) oferece Wallpaper (`auto`), iRiS Ink, Catppuccin Latte, Sakura, Zen Garden, Vitesse Light, Catppuccin Mocha/Macchiato/Frappé, Rosé Pine, Tokyo Night, Nord, Gruvbox Material, Kanagawa, Everforest, Dracula, One Dark e Material Black. O seletor de **linguagem do solver**, separado, oferece `iris`, `washi` e `material:{tonalSpot,vibrant,expressive,fidelity,monochrome}`; AIRISU vem do Design. A base tem paleta Custom, suavização de presets e agendamento dia/noite opcional; não são controles do snapshot.

**Subestilos por conteúdo.** Ilha: `halo`, `ledger`, `tiles`, `dial`, `marquee`, `duo`, `headline`, `rings`, `aura`, `status`, `forecast`, `world`, `comet`, `lumen`, `glyph`, `tide`. Widgets: `iris`, `prism`, `material`, `instrument`, `readout`. Settings: `prism`, `classic`, `folio`, `original`. Bloqueio: `iris`, `centered`, `corner`, `bill`, `minimal`. Bolhas: `glass`, `tint`, `outline`. Cards e materiais têm catálogos próprios (§5). Uma interface independente acompanha os **tokens** desses estados; não é obrigada a oferecer layouts ou skins exclusivos de cada superfície da Shell.

## 4. Cores e tokens visuais

**Pipeline da Style X.** A base abastece `Appearance.colors/m3colors`, inclusive a partir da geração global de cores do wallpaper. No piloto `MaterialThemeLoader` lê o cache Ryoku `colors.json`; Auto reaplica o cache, não roda de novo `switchwall.sh` nessa rota. `IrisWashi` coleta sementes de wallpaper/primária/secundária/terciária/fundo, acentos, papel, ajustes e esquema, espera 60 ms e deduplica pedido + versão. Um solve por vez, com nova rodada se houver mudança durante o processo. Invoca `inir-accel washi` 0.1.6 (versão interna de solve 32 nessa fonte); só aceita paleta com os três esquemas. No piloto o cache é `${genericCachePath}/ryoku/style-x/iris-washi.json`, com fallback de `defaults/iris-washi.json`. O port retira o feedback de `iris-seeds.json` da resolução. Não confundir essa entrada com `IrisAppsSync` upstream, que sincroniza paleta opaca de apps com a paleta global em Auto, nem com o snapshot da §13. Fontes: `I/style/IrisWashi.qml:17–124`; [patches públicos de Washi](https://github.com/raellv7a-pixel/Code-Zero/blob/6c7c663430c7c8073f26b0064f4c2d88096330ea/release/repo/assemble-style-x.sh#L727-L778) e [loader global](https://github.com/raellv7a-pixel/Code-Zero/blob/6c7c663430c7c8073f26b0064f4c2d88096330ea/release/repo/assemble-style-x.sh#L915-L938).

**Ajustes.** Pigmentos de tema, wallpaper, Design ou matiz personalizado; acento nomeado (`blue/mint/rose/lilac`) e destaque (`orange/yellow/red/pink/green/accent`), rampa M3 e paletas de widgets `wallpaper/system/spectrum/mono`. Signal pode seguir tinta, wallpaper ou pigmento escolhido; Anime é overlay opt-in (`sakura`, `neo-tokyo`, `unit-01`, `magical-girl`, `spirit-forest`), não estado funcional. Por esquema, `tune.<scheme>.{tone,warmth,colour,widgets}`; defaults nessa ordem: Dark `(0,20,100,100)`, Ink `(0,50,100,100)`, Light `(-8,38,85,110)`. O code path de tinta Dark pode usar papel Ink; Ink pode usar linguagem Washi ou do estilo. Combinações de papel: Night/Kuro/Sumi/Usuzumi, Shironeri/Kinari/Torinoko/Sumi e Bright/Soft/Calm, respectivamente (`I/settings/IrisOptions.qml:506–524,668–683`; `I/style/IrisStyle.qml:478–503,857–1016`). `IrisMood.factor()` modula tweaks quando ativado; não é um estado exportado.

| Papel | iRiS | Ryoku.Ui | Regra de consumo |
|---|---|---|---|
| Fundo, placa e elevação | `surfaceOpaque`, `surfaceHighOpaque`, `surfaceHighestOpaque`, `raised`, `appsSurface` | `paper`, `paperLift`, borda `line/lineStrong` | Use nível semântico e contorno; não gere placas escurecendo todas as cores, o que inverte a relação em Light/Ink. |
| Texto e contorno | `text`, `textSecondary`, `textTertiary`, `border`, `borderStrong`; secundário/terciário do estilo podem ser compostos em alpha | `ink`, `inkDim`, `inkMuted`, `inkFaint`; `bone/inkOnBone` é par inverso | Texto de ação e valor não deve usar o token mais fraco. Avalie a cor após composição com o fundo efetivo. |
| Interação | `fillQuiet/fill/fillHover/fillActive/fillStrong`, `accent/inkOnAccent`, `accentFill/inkOnAccentFill`; destaque, signal, focus | `tint5/10/16`, `sun`, `bone`, foco de cada controle | Selecione um par, não misture foreground de `accent` com `accentFill`; foco/seleção/press/inativo são estados diferentes. |
| Feedback semântico | `success`, `warning`, `danger` e variantes de fill/on; `onTintFor()` escolhe entre claro e escuro legível | `alert` é vermelho fixo no kit base; o kit não exporta todos os pares do iRiS | Indicador deve trazer texto, ícone e estado acessível, não depender só de matiz. No v1, `tertiary` vem de sucesso e **não há warning dedicado**. |

`R/Singletons/Tokens.qml:26–47,103–187,330–363`: paleta nomeada `shell.json.themePalette` → `colors.json` quando `theme.json.followWallpaper` → assinatura Ryoku (ex.: `paper=#000000`, `paperLift=#0a0a0a`, `ink=#cdc4ba`, `alert=#e2342a` como fallbacks, não cores obrigatórias). Observa os três arquivos e faz transição de paleta após a primeira carga se permitido. `Ink.legible()/ratio()` auxilia contraste; não resolve a mesma paleta que `IrisStyle`.

**Contraste.** Washi trabalha com luminância relativa, quantização sRGB e metas de 7:1 para texto principal, 4,5:1 para secundário e texto de ação, 3:1 para marcas/terciário e warning; variantes têm pares próprios. `Lume` estima a parte mais adversa da imagem e aumenta véu/frost; não mede todos os efeitos da cena nem certifica Design de terceiros. Prism calcula `accentInk` para 4,5:1 sobre o rail, não para todos os fundos. Para homologação: corpo e texto acionável ≥4,5:1, texto grande e indicadores/contornos funcionais ≥3:1, com 7:1 desejável no texto principal quando possível. Verificar estados, imagens claras/escuras e combinações reais, incluindo os presets escuros, claros e Ink; se a imagem não permitir contraste, reforçar scrim ou usar opaco. Fontes: [`washi.rs`](https://github.com/snowarch/inir-accel/blob/v0.1.6/crates/inir-core/src/washi.rs#L1354-L1483), `N/services/Lume.qml:38–136`, `I/style/IrisStyle.qml:1050–1218`, `I/prism/core/PrismTheme.qml:13–73`.

## 5. Materiais e superfícies

| Eixo | Existente | Uso portátil |
|---|---|---|
| Papel/base | `black` Black/Washi/Snow, `graphite` Graphite/Kraft/Silver, `midnight` Midnight/Mist/Sky (Dark/Ink/Light); `wallpaper` e `theme`. | Papel opaco do snapshot e seus degraus de container. Background, cards e ações não devem ter a mesma elevação por padrão. |
| Textura | `flat`, `solid` (Ricelin), `aurora`, `angel`, `regalia`, `afterglow`, `leak`, `streak`. Afterglow grades `dusk/cyber/fog/acid/wallpaper`; Leak `haze/tide/moss/prism/ember/orchid/polaroid/accent/wallpaper`, formas `haze/lens/burn/orbs/beam`; Streak `aurora/colours/wallpaper`. Intensidade, alcance, grão, luz de frame/widgets e pintura do wallpaper são parâmetros distintos. | Placa sólida ou gradiente controlado pelo papel/foreground; shader opcional só sobre conteúdo próprio, em área limitada. Não congelar um hex de um grade como token global. |
| Vidro | `off`, `wallpaper`, `compositor`; mistura, frost, translucidez, cor de borda e overrides por superfície. Design pode recusar vidro. No caminho global, compositor indisponível → sólido; alguns Fields/placas com override podem cair para wallpaper. | Use `IrisGlassPane` como referência, não como import autônomo. Blur de uma imagem ou de camada **do próprio app** é local, não blur do desktop; fallback opaco com scrim e contorno. |
| Placa, borda, sombra | `controlPlate: none/veil/glass/solid`; cards `welded/floating/plain/vibrant` governam gap, padding, material, alça e raio; fluidos podem partilhar campo. Borda `none/line/light`, 1–3 pixels de dispositivo, rim neutro/acento/destaque, sombra, aura `off/subtle/vivid` e luz de borda. Moldura Organic Edge: `silk/aurora/contour/liquid`. | Sombra local curta, contorno de baixa hierarquia, placa simples; não duplicar sombra numa junção. Semântica de interação não pode depender de brilho. |
| Overrides | Dock `inherit/solid/glass/blur`; widgets `glass/clear/solid/tinted`; lock `glass/tint/none`; `surfaces.<id>` permite material (onde declarado), raio, velocidade e morph. A solda ao frame herda o material dele; uma placa local pode escolher outra composição. | Preferências específicas de app devem ser restritas ao seu próprio conteúdo; a janela não precisa imitar barra, frame ou lock. |

**Implementação e custo.** `I/style/IrisStyle.qml:524–839,1143–1250,1402–1431` resolve receitas, bordas, elevação e raio. `I/components/IrisSurface.qml` usa `PanelSurface` e pode aplicar Leak/Streak. `IrisPlate`, `IrisControlPlate`, `IrisHeaderScrim/Fade`, `IrisBodyShadow/Light`, `IrisGlassPlate/Edge` e `IrisPrismHaze` são placas, recorte, sombra e iluminação; `IrisMediaBackdrop` borra arte; `IrisGlassBackdrops`/`IrisGlassSource` partilham textura de wallpaper por janela, alinhada à cena, com `MultiEffect` e blur a meia resolução. `IrisGlassPane` mantém fundo opaco até a textura estar pronta. Nada disso captura outras janelas.

**Chassi.** `I/field/IrisField.qml` + `IrisField.frag` pintam contornos por distância assinada (SDF), com até 20 formas e dois joins por forma. O montador gera QSB Plain/Glow/Leak/Streak a partir do mesmo GLSL. Entrada de cena inclui forma, cantos, junções, glass/frost, luz, arte e material; é uma pintura conjunta de sombras/contornos/junções, não pilha de retângulos. `IrisLeakPlate.frag`, `IrisStreakPlate.frag`, `IrisAfterglowWallpaper.frag`, `IrisLeakWallpaper.frag`, `IrisLightWash.frag`, `prism_refraction.frag`, `PrismGlass.frag` e `PrismBands.frag` são caminhos especializados para placa, wallpaper, luz, Prism ou widgets. Um efeito local pode ser isolado com suas texturas/dados e QSB compatível; não importa os namespaces nem o chassi inteiro só para obter um gradiente.

**Compositor.** Layer-shell determina camada, entrada, teclado e zona de exclusão; não ativa blur sozinha. No upstream, `IrisCompositorBlur`/`Appearance.nativeBlurSupported` sondam Niri nativo (26.04+ e `ext-background-effect-v1`), e `IrisBlurRegion` publica `BackgroundEffect.blurRegion`. Umbriel tem rota upstream por regras do compositor, não a mesma API. A geometria rasterizada da região é distinta da cobertura antialias do SDF; `IrisWaveBlur` usa strips auxiliares e há gates de capacidade adicionais no runtime. Não prometer o mesmo suporte em Hyprland, X11 ou a um toplevel qualquer. Para uma janela independente, escolha fundo opaco primeiro; use blur nativo apenas após detectar capacidade e sem depender dele para contraste ou legibilidade.

## 6. Geometria

Quando uma superfície **muda de função sem deixar de ser o mesmo objeto**, interpole seu contorno completo a partir da origem. Preserve o alinhamento e raios concêntricos (`IrisStyle.concentric(outer,inset,floor)`), evite gargalos entre dois volumes disparados por um mesmo gesto e mantenha colunas, bordas e foco estáveis ao interromper ou inverter. Uma conexão estreita só para sugerir parentesco não é continuidade. Se os objetos são independentes, use separação deliberada em vez de solda.

| Correção | Implementação que fundamenta a regra |
|---|---|
| Notificação integrada à Ilha | [`X/notifications/AdaptiveNotifications.qml:25–81,170–229`](../ryoku/shell/quickshell/inir/port/notifications/AdaptiveNotifications.qml) escolhe `islandPage`, `islandnotch`, `islandheart` ou `island` e transforma a própria forma na união envolvente animada da âncora com o destino, sem criar um pescoço. Preserva ID/material/cantos/joins; o strip realmente longo preserva as faixas e recebe footprint de contato. A caixa de conteúdo é separada e só interativa após progresso `.9`. [`integration.py`](../ryoku/shell/quickshell/inir/port/notifications/integration.py) substitui a forma por ID; viewport sem espaço ou chassi indisponível tem fallback, não conexão forçada. |
| Menu integrado à Dock | No [`app-menu.py` público](https://github.com/raellv7a-pixel/Code-Zero/blob/6c7c663430c7c8073f26b0064f4c2d88096330ea/ryoku/shell/quickshell/inir/port/app-menu.py#L22-L242), a mola altera largura, altura, raio, deslocamento e solda do mesmo corpo `id:"dock"`. O corpo estende-se por baixo da borda; `menuRail` é colorido dentro da cobertura SDF e se dissipa sobre a solda. A Palette fornece busca embutida sem outro corpo ou sombra. `applicationsOpen` é a intenção; `applicationsPresent` retém a superfície até a retração. As regras estruturais estão nos [testes do Menu da revisão pública](https://github.com/raellv7a-pixel/Code-Zero/blob/6c7c663430c7c8073f26b0064f4c2d88096330ea/tests/ui/style-x-app-menu.py). |

**Três geometrias distintas:** contorno pintado, máscara de interação, reserva para janelas. `I/frame/IrisReservations.qml` reserva o estado de repouso; uma expansão de painel não aumenta essa reserva. Transfira para aplicativos a origem estável, um corpo por transformação, medição pelo viewport útil, clipping e alvos coerentes com o progresso. Não transfira zona de exclusão, captura global de teclado, sensores de borda ou contrato de múltiplas saídas a um aplicativo comum. Movimento reduzido deve levar corpo, foco e hit targets ao estado final, sem precisar esperar uma mola.

## 7. Tipografia e iconografia

| Contexto | Famílias/papéis | Fonte |
|---|---|---|
| iRiS | Geist leitura, Geist Mono para voz monoespaçada, Archivo SemiExpanded para figuras grandes; Inter/Inter Display, Rubik, Montserrat conforme preset e instalação. Papéis de texto: meta 12, corpo 14, headline 15, título 18/24, números 22/32/48/72 na escala-base. Mono de legenda ~10/11; valores tabulares evitam jitter. `IrisText` resolve peso e papel. | `I/style/IrisStyle.qml:105–136,230–308`, `I/components/IrisText.qml`, `I/settings/IrisOptions.qml:479–488`. |
| Prism | Fontes do Style-X, tipo e neutros próprios: 11/12/13/14/18/28/30 para caption, small, body, row, head, title, display. Art separada no escuro. | `I/prism/core/PrismTheme.qml:13–73`, `prism/controls/PrismText.qml`. |
| Ryoku.Ui | Fraunces exibição, Space Grotesk UI, SpaceMono Nerd Font mono, Noto Sans CJK JP onde necessário; RyoStore organiza a hierarquia com esses tokens. | `R/Singletons/Tokens.qml:103–164`. |
| Port/consumidores | O piloto carrega Roboto Flex, Gabarito e Oxanium, conforme fontes instaladas. O snapshot dá nome da família, não envia arquivo; X-Music e X-IA retêm fontes locais quando não houver dado válido ou a face não estiver instalada. | Montador `119–131,727–734`, [`style-x-inputs.tsv`](../release/repo/style-x-inputs.tsv), §13. |

Combine famílias por função, não pelo nome do tema. Use faces com cobertura para os idiomas suportados, dígitos tabulares em telemetria/preço/relógio, wrap para instruções e suporte à expansão de texto em vez de truncar ações primárias. Material Symbols, glyphs Nerd e marca iRiS não são intercambiáveis. iRiS oferece `glyph/iris/tile`, forma `auto/round/square`, cor `auto/area/accent/mono`, voz `rounded/standard/sharp` filtrada pela fonte, preenchimento `auto/filled/outlined` e peso `light/regular/bold`. Um ícone é representação de uma ação, não o seu rótulo; use nome acessível e semântica de estado, inclusive se a opção compacta esconder texto.

## 8. Espaçamentos e densidade

- `Tokens.s1…s7`: 4/8/12/16/24/32/48, `radius=6`, `rowH=48`, `railW=268`, `ctlH=26` no kit Ryoku. `Tokens.px()` e `uiScaleFor(output)` (0,5–2, mapa `displays.ui_scale`) não substituem DPI/escala de saída. `Spans` organiza uma grade lógica de 12; não obriga detalhes de todos os apps a seguirem 12 colunas.
- iRiS separa `density` (0,8–1,35, geometria) de `typeScale` (0,75–1,6, fonte/ajuste de texto). Ladder base: panel 22, sheet 22, plate 18, card 18, tile 13, row/chip 7, micro 4 antes de Design, Look e escala. O raio tem teto pelo tamanho do elemento. No piloto, `settingsDensity` multiplica `density` pela escala de interface da saída; `PrismTheme.dp()` arredonda com essa densidade, sem forçar a mesma escala da tipografia. Menus têm densidade `compact/regular` separada.
- Derive módulos de espaçamento, altura de controle e raios a partir do tema disponível e de espaço real. Breakpoints dependem do tamanho mínimo de conteúdo, densidade, texto expandido e dispositivo de entrada. Uma linha de 31d/34d na Shell é evidência de desktop, não alvo universal de toque. Teste escala de fonte alta com o aplicativo estreito, não apenas DPI alto com janela maximizada.

## 9. Biblioteca de componentes

**D**: importação direta no contexto indicado; **A**: adaptar dependências, tema, interação ou modelo; **P**: privado/de domínio. O catálogo exato de tipos declarados vive nos `qmldir`. As propriedades abaixo são pontos de entrada, não uma promessa de API estável nem de acessibilidade uniforme.

### Ryoku.Ui: importação direta onde o pacote, Qt e suas dependências existem

| Arquivos em R | API/configuração e comportamento | Reuso |
|---|---|---|
| `Btn.qml`, `IconBtn.qml` | `text` ou `glyph`, `armed`, `stealFocus`, `act()`; `Btn.primary/compact/motionEnabled`. Hover, press e borda de foco usam `Tokens`; ativação por tecla no `Btn` quando focado. `stealFocus` é opt-in para gravar edição antes de salvar, não padrão para linhas efêmeras. | D; completar nome, foco e semântica acessível no host. |
| `Sw.qml`, `Multi.qml`, `Slid.qml`, `Step.qml` | Switch `on/toggled`; seleção múltipla `options/chosen/toggled`; sliders `value/from/to/modified`; stepper adiciona `stepBy`. Use `Multi` para escolhas independentes, `Seg` para exclusivas; não há um `CheckBox` nominal no `qmldir` Ryoku. | D; validar foco/teclas e anúncio da posição/seleção no controle final. |
| `Field.qml`, `Picker.qml`, `AppPicker.qml`, `PickBar.qml` | Campo `text/placeholder/toolbar/tabular/readOnly/secret/sensitive/clearOnEscape`, `edited/committed/accepted/escaped`; pickers de lista com filtro/foco ao abrir. `AppPicker.apps` aceita nomes com `cmd` ou `desktopId/iconSource`; emite `picked(string)`; ↑/↓ e confirmação. `PickBar.value/count/labels` emite `opened`. | D; catálogos e execução são responsabilidade do consumidor. |
| `Seg.qml`, `Chips.qml`, `Tabs.qml` | `options/labels/current/chose(key)` nos segmentados, navegação pelo teclado; `Tabs` traduz label na pintura, emite a chave original e reserva espaço do marcador para evitar reflow. | D; tema `Tokens`, não seleção de `IrisStyle`. |
| `SettingCard.qml`, `SettingRow.qml`, `Cell.qml`, `Section.qml`, `CardColumns.qml` | Card `title/kana/collapsible/expanded/summary/content`; linha `label/desc/value/unit/def/source/changed` e slot `control`, commit/reset. `Cell` calcula altura e estado alterado. `Section.span()` e `CardColumns.minColumnWidth/maxColumns/fillTo` organizam colunas; filho `fullWidth` quebra a banda. Card gira chevron e muda altura/fade. | D; use dados de domínio próprios; não confunda um grupo com superfície acionável. |
| `ScrollRail.qml`, `WheelScroll.qml` | Rail tem `motionEnabled`; roda opera no `Flickable` ancestral. | D no layout esperado; não capturar roda de outro nível sem necessidade. |
| `FileDialogHost.qml`, `PickFile.qml`, `DeferredFileView.qml` | Diálogo nativo `folders/title/nameFilters/currentFolder`, `open()/accepted/rejected`; encerra ao trocar a Window e coopera com o foco do host. Folha `PickFile` tem `foldersOnly/fileFilters/startFolder/picked/canceled`. `DeferredFileView` trata leitura com `readRetryLimit/textReady`. | D com dependências Qt/Quickshell; política de diálogo depende da janela e plataforma. |
| `Empty.qml`, `ActionBar.qml`, `FingerprintScan.qml` | `Empty.caption` distingue vazio; `ActionBar.dirty` separa salvar, reverter rascunho, reset e diff. `FingerprintScan.phase/progress` tem pronto/em curso/sucesso/falha. | D para vazio/transação; biometria P no domínio; pulso/feedback precisam de revisão de redução de movimento. |
| `Gallery.qml`, `Preview.qml`, `HeroCrop.qml`, `DitherImage.qml`, `AvatarImage.qml` | Galeria recebe `options` com `key/origin/draw`, `painter`, `current/chose`; `Preview.label/tag/live/offText/content`; crop `source/focalX/focalY/strength/fallbackSource`; dither usa shader (`status/shaderFailed`); avatar usa convenção local de usuário. | D para galeria/crop com assets; A para avatar e fallback de shader. |
| `SpectrumField.qml`, `AuraField.qml`; `Anim.qml`, `Entrance.qml` | Renderizadores recebem níveis/setores, picos e energia; não devem iniciar um coletor. `Anim.type`; `Entrance.index/stride/maxDelay/shown/rise/content` (ver §10). | D com shaders distribuídos; A para gates do produtor e ponte Style-X. |
| Outras exportações no `qmldir` | `Grain`, `Motif`, `Marginalia`, `Pixel`, `Reg`, `Ticks`, `Watermark`, `Barcode` são decoração; `KeyboardMap`, `Keycap`, `KeyChord`, `KeypressStack` são visualização de teclado; `HotspotPanel` depende de serviço. JS: `SpectrumMath`, `AuraMath`, `PlaceMath`, `KeypressMath`, `BtName`. | Decoração e matemática D em seu domínio; hotspot e estado do sistema não são primitives de app. |

### iRiS, iNiR, Prism e port não são um kit externo instalado

| Arquivos | API/configuração e estados | Reuso |
|---|---|---|
| `I/components/{IrisButton,IrisIconButton,IrisChip,IrisTile}.qml` | `IrisButton.selected/quiet/emphasized/danger/skinPart/skinData/foreground`; icon button `materialIcon/iconSize`; chip `glyph/label/order/artwork`; tile `on/live/figure/unit`, `clicked/pressAndHold`. Feedback segue Look e skin, seleção não é atividade em curso. | D na família; A fora, separar `IrisStyle`, `IrisDesign` e skin. |
| `I/components/{IrisSwitch,IrisSegmented,IrisSlider,IrisScrubber,IrisCapsuleSlider,IrisWheelPicker,IrisPopupButton}.qml` | Switch tem mola de seleção; segmento `options` (`value,label,glyph?,swatch?`), `current/pictured/glyphOnly/accessibleName/picked` e estado rádio. Slider `value/moved`; scrubber `value` fracionário, `seekable/stepSize/moved/seekRequested`, separa prévia e commit, com setas. Capsule acrescenta `icon/muted/vertical/iconClicked`; Wheel `columns/values/moved`; Popup usa opções e divulgação. | D na família; A fora. |
| `I/components/{IrisField,IrisTypeAhead,IrisActionRow,IrisScrollBar,IrisScrollEdge,IrisScrollFeel}.qml` | O primeiro é campo de texto baseado em `MaterialTextField`, **não** `field/IrisField.qml`. Type-ahead transfere teclas imprimíveis a `field` via `take(event)`. Row mede os controles visíveis; scroll edge recebe `flick` e desenha fade; scroll feel coordena elástico e revelar foco. | A fora; preservar IME, seleção, recorte e scroll do host. |
| `I/components/{IrisDesktopMenu,IrisTrayMenu,IrisTrayStrip}.qml`; `N/modules/common/widgets/{ContextMenu,TextInputContextMenu,PopupToolTip,StyledToolTip}.qml` | `IrisDesktopMenu.model/anchorItem/opensToward/requestOpen/close` usa overlay por saída, teclado e morph; tray adapta SNI. iNiR traz menu ancorado, ações de texto e tooltip lazy com delay frio 500 ms. Tooltip não substitui nome acessível. `N/modules/common/m3/M3ToolTip.qml` especializa o tooltip. | Menu/tooltip A com janela/tema corretos; tray P. Nenhum tooltip próprio no `qmldir` Ryoku. |
| `N/modules/common/widgets/{WindowDialog,ShellSheet,FilePickerDialog,ColorPickerDialog,MaterialPlaceholderMessage,PagePlaceholder,ToastNotification}.qml` | Diálogo compõe título/corpo/ações; shell sheet tem `content/dismissed`; pickers têm `open/accepted/rejected`; placeholders `title/description` ou `text/explanation/helpfulAction`; toast `title/message/isError/duration`. | A para tema e host; nenhuma peça substitui a semântica de confirmação ou erro por conta própria. |
| `N/modules/common/widgets/{StyledSwitch,RippleButton,MaterialTextField,StyledSlider,StyledSpinBox,StyledListView,CollapsibleSection,PanelSurface,ToolbarTabBar,SecondaryTabBar,NavigationRail}.qml` | Controles Qt/Material herdados; `PanelSurface.elevation/borderless/cardStyle/opaqueSurface`; seção `title/expanded/collapsible/contentData`; lista `dragIndex/animateAppearance/animateMovement`; barras `currentIndex`, trilho `expanded`. | A; `Appearance` e, em parte, registro de busca/config/serviços. Preferir primitives Qt equivalentes se só interessa o comportamento. |
| `I/prism/controls/{PrismField,PrismChoice,PrismChips,PrismSlider,PrismHue,PrismCurve,PrismSwatches,PrismDesigns,PrismIcons}.qml` | Campo `text/placeholder/commitOnEdit`; choice `choices/current/room/open/picked` recolhe quando não cabe ou acima de 4 opções; sliders distinguem `live` e `committed`; curva edita quatro coordenadas Bézier; swatches, ícones e designs são galerias de opção. | A controles; `PrismRow`, `PrismState`, `PrismModel` e sidebar P; guardam regras de Settings, não dados genéricos. |
| `I/components/{IrisArtwork,IrisImage,IrisMediaBackdrop,IrisMarquee,IrisDotRing,IrisDotStrip,IrisBadge,IrisVisualizer}.qml`; `N/modules/common/widgets/{Graph,CircularProgress,StyledProgressBar,MaterialLoadingIndicator}.qml` | Artwork `source/appIcon/radius/decodeSize`; marquee só com overflow; ring `value/indeterminate/count`, strip orientável, badge `count/size`. Visualizador `running/style/bars` usa espectro iNiR. Graph recebe `values`; indicadores aceitam progresso e estado indeterminado, com gates variáveis de movimento. | A para efeitos/tema; não importar serviço de espectro ou mídia apenas para renderizar dados. |
| `X/vitals/{VitalsGraph,VitalsBar,VitalsTile}.qml`; `I/wallpaper/`; `X/IrisAppMenu*.qml` | Gráfico `history/seriesKey/seconds/compact`, barra `level/tint/segments`; tile `title/content/navigates/picked`. Galeria de wallpaper exige engine/host. Menu usa `section/categoryId/folderId/focusKey`, `back()`, grade virtualizada e store próprio. | A gráfico/tile; P para feed, picker de wallpaper e roteamento/modelo do Menu. |
| `X/IrisDisplayTransaction.qml`, `X/IrisNetworkSecret.qml`, `X/notifications/NotificationCenter.qml`; `I/components/*List.qml`, `I/control/IrisControlGrid.qml` | Transação de monitor, formulário de credencial, histórico/ações de notificação, listas de áudio/rede/Bluetooth/displays e grade de controles com edição são fluxos de domínio. | P; reutilizar ideia de estado, confirmação e acessibilidade, não dependências ou socket. |

No web, [`ryoku/rashin/web/src/lib/ui/`](../ryoku/rashin/web/src/lib/ui/) e [`kit.css`](../ryoku/rashin/web/src/lib/ui/kit.css) são o kit **do X-IA**, baseado em Svelte/bits-ui; `Dialog.svelte` define título, descrição e política de foco inicial. O snapshot não distribui esse kit. No RyoStore, `ProductGrid`, `ProductDetail`, `InstallAction` e `InstallProgress` são específicos de catálogo e instalação; seu padrão de teclado/progresso pode ser aproveitado sem copiar lógica de pacote.

## 10. Catálogo de animações

Não há um único interruptor comum. `Tokens.reduceMotion`, `Perf.reduceMotion`, `Appearance.animationsEnabled`, `IrisStyle.motionEnabled`, `PrismTheme.ms()` e a preferência do WebKit/navegador têm fontes e alcances diferentes. Para um app que recebe o snapshot, combine seu `reduceMotion` com a preferência do sistema e a opção mais restritiva do próprio app; tempos CSS não param Canvas, vídeo, `requestAnimationFrame` ou molas QML automaticamente.

| Camada | Parâmetros compartilhados | Fonte |
|---|---|---|
| Ryoku.Ui | `snap/move/swap/flap`: 90/170/210/110 ms, `ease=OutCubic`, `easeSnap=OutQuad`. Animation families Standard/Emphasized 200/400/600/1000; Spatial 350/500/650; Effects 150/200/300, curvas Bézier próprias. `dur(ms)` escala por `shell.json → theme.motion.scale`, ou zera se reduzido. | `R/Singletons/Tokens.qml:153–157,186–217,251–292`, `Anim.qml`. |
| Shell Ryoku | `Motion.dur` lê `Perf`; redução explícita, low power, Saver ou Game Mode. Exemplos: reveal 250, sidebar 400/200, push 420, linha 200, hover 150, wallpaper 200, notificação 420/340. Dwell de mostrar/ocultar não é duração de animação. `Ryoku.PluginKit.Motion` tem próprios literais (140/300/420/820/260/1100; pulse 420), sem gate master. | [`Motion.qml`](../ryoku/shell/quickshell/shell/services/Motion.qml), [`Perf.qml`](../ryoku/shell/quickshell/shell/services/Perf.qml), `Ryoku.PluginKit/Singletons/Motion.qml`. |
| iNiR | Multiplicadores `movement/enterExit/clickBounce/scroll`; clássico state-change 180, move 500, enter/exit 400/200, fast 200, resize 300, click 400, scroll 200. Presets contextuais mudam cadência/scale; Cookie/ZZZ têm overshoot espacial. `SmoothedAnimation` 1400/2600, `SpringAnimation` nativa spring 3.2/damping .28, gates explícitos para física. | `N/modules/common/Appearance.qml:298–380,856–1034`, `calcEffectiveDuration()`. |
| iRiS | Base 220 ms (100–400 sem override de Design), `feedback` 100, `reveal` 140 na base. `springFor(intent,surface)` combina `emerge/recede/move` com tempos, bounce e override por superfície; `curveOf` aproxima mola para consumidores declarativos. Curvas diretas `expressive (.16,1,.3,1)`, `standard (.2,0,0,1)`, `gentle (.4,0,.2,1)`, `swift (.3,.9,.2,1)`, `fold (.3,0,.2,1)`, ou custom limitado. | `I/style/IrisStyle.qml:1588–1780`; `I/components/IrisSpring.qml`. |
| Prism | `PrismTheme.ms(n)` conserva a cadência própria ou zera. Pills/round escala 140/cor 120; switch 260 `OutBack`, cor 180; choice 240; slider 180 fora de drag; field 160/260/200. Não escala esses literais pela velocidade iRiS. | `I/prism/core/PrismTheme.qml:69–72`, `prism/controls/`. |

| Morph iRiS | Resposta `emerge/recede/move` como fator da base | Entrada do conteúdo |
|---|---|---|
| `direct` | 1,8 / 1,2 / 1, Bézier | `drop` |
| `liquid` | 1,9 / 1,3 / 1,15, bounce seletivo | `drop` |
| `glide` | 2,1 / 1,5 / 1,35, sem bounce | `drop` |
| `snap` | 1,25 / 0,95 / 0,85 | `fade` |
| `elastic` | 2,2 / 1,4 / 1,5, bounce mais visível | `inflate` |
| `instant` | 1 / 1 / 1 na tabela; resposta 0 no override local de `springFor` | `fade`, fração quase imediata |
| `tuned` | 1 / 0,64 / 0,64, `standard` | `drop` |

A duração final de mola não é o tempo-base. `IrisSpring.to/value/velocity/intent/surface/animate/minimum/epsilon` preserva a velocidade em mudança de destino, limita o passo e para em repouso; `jump()` resolve imediatamente. `IrisMorphSurface.open/contentReady/origin/originItem/originScene/radius/corners/settles` aquece conteúdo, preserva contorno e move/revela em fases; pode delegar pintura ao Field (`fieldBacked/chassisKey/chassisJoin`) ou usar placa própria. Frost chega antes do fim da apresentação para não simular vidro com fade do texto. Transforme posição/escala/opacidade sem recalcular layout inteiro quando o tamanho semântico não mudou.

| Movimento e estados | Exemplos e transferência |
|---|---|
| Entrada, saída, reversão | `R/Entrance.qml`: degraus de `index`, delay limitado, `Translate` sem alterar medida e fade; `BarsRoute.qml` na Central de Controles Ryoku usa por card. `I/IrisFamilyTransition.qml`, `N/modules/common/FamilyTransitionOverlay.qml`: transição de família, hold/watchdog de montagem, não transição genérica de página. `I/prism/PrismWindow.qml` usa opacidade/escala/tamanho. |
| Expandir, recolher, navegar | `R/SettingCard.qml:81–109` gira chevron e expande altura/fade; `PrismPanel.qml` rail 240 ms e navegação/scroll 360 ms; `N/modules/common/widgets/{Revealer,FadeLoader,StyledListView,StyledTextChange}.qml` separam revelação, vida do Loader, add/displaced e troca de texto. Vitais e Clima têm reveal local 170 ms; troca de aba em Mídia também muda assinaturas da fonte, não apenas opacidade. |
| Feedback de seleção e pressão | `IrisSwitch`, `IrisSegmented`, `IrisControlGrid` (geometria só em edição), `R/Keycap` (press/hold e flap), `N/.../RippleButton` (cores sem overshoot). Botão/alternância devem permanecer reconhecíveis no frame estático. |
| Transformação e timing contextual | `X/notifications/AdaptiveNotifications.qml` usa `IrisSpring` no bloom e ativa conteúdo após `.9`; Dock/Menu usa `IrisStyle.contentAt(spread)` e desliga uma segunda entrada da Palette. A notificação nativa Ryoku (`shell/modules/notifications/NotificationPopups.qml`) é outro caminho slide/fade/scale, não o morph da Ilha. |
| Carregamento e movimento contínuo | `IrisDotRing/Strip` param loop quando oculto/sem movimento; `IrisPulse` cosseno com meio período 700 ms para gravação; `IrisMarquee` aguarda 2600 ms e só rola com overflow; `MaterialLoadingIndicator` obedece visibilidade da janela e política. X-IA `ThinkingOrb.svelte` encerra `requestAnimationFrame` fora da vista e exibe estado estático reduzido. |
| Reatividade e mídia | `IrisVisualizer` e `SpectrumField/AuraField` renderizam nível; o produtor Ryoku `shell/modules/visualizer/Motion.qml` desacelera/para em silêncio e limita FPS. Letras: segue linha atual enquanto habilitado, sem disputar rolagem manual. Clima `WeatherSky.qml`: ciclo 7,2 s só ativo/visível/permitido. `N/.../MediaCrossSlideImage.qml` e `WallpaperCrossfader.qml` tratam troca da arte, não as janelas do compositor. |

**Limites confirmados:** pulso de `R/ActionBar`, tempos de `FingerprintScan`, hover de `Picker` e spinner de `I/wallpaper/WallpaperSearch.qml` não demonstram o mesmo gate local. Não usar esses widgets como evidência de suporte completo a redução. Não importar `IrisMotionMeter` (diagnóstico) ou `IrisAnimationSettings` (curvas do compositor) como política de movimento do app. Tempos de debounce, aprovação, timeout de notificação e coleta não são animações.

## 11. Padrões de navegação

- **Níveis diferentes, controles diferentes:** rail/sidebar para destinos persistentes e categorias; tabs/segmentado para vistas irmãs; chips para filtros de estado; resultados de busca devem resolver o mesmo destino/controle que a navegação normal. A busca não precisa duplicar o painel que encontrou.
- **Voltar preserva contexto:** Esc fecha primeiro menu/diálogo/lightbox ou limpa consulta conforme a camada; ao sair do detalhe, devolva foco e posição ao elemento de origem. `PrismPanel` usa busca, deep links, voltar/avançar; RyoStore restaura seleção/offset; X-IA preserva preferências do rail/inspetor por lane.
- **Ações de maior consequência têm lugar claro:** aplicar/descartar separados de editar; monitores no Prism pedem manter/reverter; aprovação X-IA não vira confirmação implícita do chat; RyoStore distingue instalar, atualizar e a fase em curso. Atalhos não podem ser o único caminho.
- **Dimensões e entrada:** comece no destino mais útil, empilhe ou recolha coluna auxiliar quando deixar de caber; não oculte sem rota alternativa. Setas para grupos e grades, Tab/Shift+Tab entre regiões funcionais, Enter/Espaço em ações, sem interceptar IME. Não copiar `Super` global, hover sem alternativa ou navegação de compositor para janelas comuns.

## 12. Padrões de organização e UX

| Superfície | Organização e comportamento confirmados | O que não generalizar |
|---|---|---|
| Prism | `I/prism/PrismPanel.qml:153–175,252–312` e `X/PrismOrganization.js`: capítulos e páginas na sidebar 232dp; cabeçalho fixo com subnav contextual, corpo em placas, rodapé transacional quando necessário. Rail secundário 300dp a partir de 1080dp, automático na Home ou se sobrar largura. Overlay até 1280×840; Floating mínimo 760×520, mesma rota. Pagina por unidades completas acima de 44 linhas possíveis, não exige rolar a sidebar para ler opções. | Hero só onde informa a tarefa (Home/Aparência/Wallpaper); neutros e sizing Prism não são padrão de todas as janelas. |
| Central de Mídia | `X/media/MediaCenter.qml`, `MediaPlayerPane`, `MediaMixerPane`, `MediaLyricsPane`: Reprodução/Letras/Mixer, largura útil ≥`540×max(d,typeScale)` ativa duas colunas, altura até 530d. MPRIS governa capacidade de seek, PipeWire agrupa os streams; seguimento das letras é opt-out ao rolar. | Timeline não existe para fonte ao vivo/sem capacidade. Não criar segundo player para controlar sessões. |
| Sinais Vitais | `X/vitals/VitalsPage.qml`, `VitalsOverview`, `VitalsGraph`, `VitalsFeed`: visão rápida → CPU/GPU/Memória/Disco/Rede, um painel ativo; wide 595d, altura até 475d, cards mudam de pilha para colunas aos 310d/460d. Traços e lacunas representam ausência; coleta a cada 2 s só com observador, sem sobrepor. | Leitura de gráfico apenas por hover não demonstra equivalência de teclado. Não cardificar toda leitura estática como botão. |
| Painel de Clima | `X/weather/WeatherIslandPage.qml`, `WeatherHourly`, `WeatherDaily`: Visão geral/Por hora/Próximos dias/Detalhes, `580×max(d,typeScale)` para largura útil e teto 535d. Até 24 horas, sete dias e escala térmica comum; detalhes por linha quando estreito; condição, procedência e última atualização distinguem cache de falha. | Exibir subgrupo só quando há dados; o visual meteorológico dinâmico é contextual. |
| Central de Notificações | `X/notifications/NotificationCenter.qml`, `AdaptiveNotifications.qml`, `integration.py`: histórico agrupado por app com expansão, vazio, limpeza, ação/resposta e leitura separados. Notificação crítica tem precedência; hover/resposta pausam tempo restante. Integração apresenta na saída focada quando apta; fallback de banner/host. | Descartar prévia ≠ apagar histórico; respeitar DND/privacidade e não duplicar servidor D-Bus. |
| Visão Geral | `I/bar/island/IslandDesktopPage.qml` e `X/IslandDestinationRail.qml`: painel de contexto (`desktop`) com perfil/app/workspaces/previsão/agenda/vitais conforme dados e configuração; atalhos de widgets só ali. | Não é **Órbita**, que trata janelas/workspaces por saída e depende de `IrisWm.windowWorkspaceMap` (`patches/style-x-orbit.patch`). |
| Controles Rápidos | `I/control/{IrisQuickPanel,IrisControlGrid,IrisControlCenter}.qml`: mesma grade por capacidade na Ilha ou Central independente, 3–6 colunas, configuração de largura e acesso a pickers do host ativo. Abertura `panel` muda o acionamento, não remove destino do trilho. | Edição, drag, rede, áudio e sessão são dados específicos; não use a grade como um catálogo universal. |
| Menu de Aplicativos | [Menu na revisão pública](https://github.com/raellv7a-pixel/Code-Zero/blob/6c7c663430c7c8073f26b0064f4c2d88096330ea/ryoku/shell/quickshell/inir/port/IrisAppMenu.qml): Todos/Favoritos/Pastas/Categorias, busca inicial, rail e catálogo com rolagens próprias, prateleiras antes da grade, lista alternativa, contexto com teclado/toque, IDs desktop estáveis. Teto geométrico 1000d×550d limitado pela saída; rail lateral da Dock preserva altura. | Pasta virtual, ocultação, drag e pin da Dock são estados separados. Não replicar binding global ou cola com a Dock em um catálogo comum. |
| Dock | `I/dock/IrisDock.qml`, `X/IrisDockPins.qml`: apps fixados/em execução, separadores ou rail lateral, magnificação opcional, auto-ocultação com dwell, menu contextual. Ícone 28–64d, padrão 40d; sensor não redefine reserva. | Não confundir menu contextual de janela com `applicationsOpen`. Não manter alvos invisíveis interceptando cliques. |
| Ilha | `I/bar/IrisIsland.qml` + `X/IslandDestinationRail.qml`: corpo compacto, atividade contextual e páginas integradas; clique abre página inicial configurada, marca de sino/mídia encaminha ao destino. Trilho mantém separação, seleção e hit só após projeção; layout horizontal/vertical, cápsula/faixa/PODS exigem encaixes diferentes. | Eventos transitórios não substituem a página inicial do usuário; não impor essa navegação a janela de app. |
| X-Music | Ryotunes `client/{App,Style,shell}.qml` e `chrome/RightPanel.qml`: barra de título com busca/provedor/conta, rail da coleção, conteúdo, fila/letras lateral e transporte fixo. Painel direito só aparece a partir de `sp(275)`, abre por padrão a `sp(350)`; anima largura do slot sem reflow interno. Mini player é superfície auxiliar distinta. | Controles próprios, `Ctrl+K` para busca, arte em destaque. Mini layer-shell sem foco de teclado e alguns ícones com interação incompleta não são referência de a11y. |
| X-IA | `ryoku/rashin/web/src/lib/app/TopBar.svelte` e `lib/pages/chat/ChatWorkspace.svelte`: sheets, workspace sessões/conversa/inspetor, transcript mantém rolagem do leitor, composer fixo e aprovação só quando aplica. ≤860px troca rail/inspetor por um painel lateral por vez; ≤600px o topo perde metadados, não o destino. | Agent, Chat e Ask não são a mesma tarefa; duas barras laterais não são requisito. `alertdialog` de aprovação não equivale ao diálogo modal do kit. |
| RyoStore | [`ryoku/apps/ryostore/quickshell/`](../ryoku/apps/ryostore/quickshell/) (`App.qml`, `StoreHeader.qml`, `ProductGrid.qml`, `ProductDetail.qml`): rail Browse/Your Store, busca, vitrine só no Discover, catálogo/detalhe/ações, instalação com fases. Grades e toolbar mudam pela largura; ao voltar, restaura foco/scroll. | Filtros de Apps/Flathub, temas e Decor não são intercambiáveis; não atribuir ao snapshot o que vem de `Tokens`. |

O padrão comum é **destino → título/contexto → conteúdo principal → ações e estado**, com disclosure para ferramentas avançadas e recuperação de erros na região apropriada. As exceções seguem a tarefa: transporte persistente, feed cronológico, telemetria, catálogo, edição transacional ou atividade do sistema. Painéis secundários não devem disputar espaço ou prioridade com a ação primária.

## 13. Contrato de aparência compartilhado

```mermaid
flowchart LR
    A["IrisStyle e IrisDesign no piloto"] --> B["IrisAppAppearance"]
    B --> S["Snapshot v1 no diretório da sessão"]
    S --> M["StyleXTheme.qml no X-Music"]
    S --> G["Resolver Go no X-IA"]
    G --> H["API local de tema"]
    H --> C["Variáveis CSS no X-IA"]
    T["Tokens.qml: configuração Ryoku e wallpaper"] --> R["RyoStore"]
    T --> M
```

### Publicação existente

[`IrisAppAppearance.qml:24–77`](../ryoku/shell/quickshell/inir/port/IrisAppAppearance.qml#L24-L77) roda quando `Config.ready && IrisGate.official` no piloto. Publica **`$XDG_RUNTIME_DIR/code-zero-style-x-theme.json`**, não config inteira nem singleton importável por outro processo. `schema: 1`; debounce 120 ms, dedup por string, `FileView` com escrita atômica e bloqueante. Ao desativar normalmente, ou destruir após publicar, escreve `{}`. Diretório vazio impede publicação; crash pode deixar arquivo válido desatualizado. Não há timestamp, lease, ID do writer, resolução por saída nem garantia de notificação por IPC.

| Papéis v1 (`roles`) | Valor resolvido na Shell | CSS do X-IA |
|---|---|---|
| `primary/onPrimary` | `accent/inkOnAccent` | `--sun/--on-sun` |
| `secondary/onSecondary` | `secondaryAccent/onTintFor(secondaryAccent)` | `--secondary/--on-secondary` |
| `tertiary/onTertiary` | `success/onTintFor(success)` | `--tertiary/--on-tertiary` |
| `background/onBackground`, `surface/onSurface` | ambos `appsSurface/text` no publicador | `--backdrop/--on-backdrop`, `--paper/--ink` |
| `surfaceContainerLow`, `surfaceContainer`, `surfaceContainerHigh` | `tinted(surfaceHighOpaque,.16)`, `tinted(surfaceHighestOpaque,.2)`, `raised` | `--paper-lift`, `--panel`, `--control` |
| `onSurfaceVariant`, `outline`, `outlineVariant` | `textSecondary`, `borderStrong`, `border` | `--ink-dim`, `--theme-outline`, `--theme-outline-variant` |
| `inverseSurface/inverseOnSurface` | `text/appsSurface` | `--bone/--ink-on-bone` |
| `error/onError` | `danger/inkOnDanger` | `--alert/--on-alert` |

Os 20 papéis são strings opacas `#RRGGBB`: o publicador compõe alpha sobre `appsSurface`. Não são instruções de pintar vidro. `appearance` contém `preset`, `design`, `look`, `scheme`, `fontUi`, `fontDisplay`, `fontMono`, `radiusControl` (`radiusRow` no publicador), `radiusPanel`, `spacing` (fator de **densidade**), `scale` (fator **tipográfico**), `motionMs` (`revealDuration`, não tabela de tempos). `reduceMotion = !IrisStyle.motionEnabled`. Não inclui fontes binárias, escala por monitor, ladder completa, overlays/shaders, iconografia, estados de hover/foco, warning, velocidade e curva de cada animação, idioma ou preferência de layout.

**Extensão opcional do v1 (X Games).** O publicador acrescenta `appearance.radiusTile/radiusChip` e o objeto `material`. `glass` é booleano (`IrisStyle.glassy`, que respeita a disponibilidade de efeitos da Shell); `tint` e `blur` são números de 0 a 1 (`glassTint`/`glassBlurAmount`); `edge` é `none|line|light` (`edgeStyle`); `plate` é `none|veil|glass|solid` (`controlPlate`). Não há caminho de wallpaper nem protocolo de compositor no objeto. Os consumidores anteriores não precisam mudar. Em [`Appearance.qml`](../ryoku/apps/xgames/qml/Appearance.qml), ausência dos parâmetros de vidro mantém as placas sólidas, sem inferir vidro pelo nome do tema. [`GameArt.qml`](../ryoku/apps/xgames/qml/GameArt.qml) desfoca só a arte visível do aplicativo quando o renderizador suporta o efeito.

### Consumidores existentes e fallbacks

| Cliente | Validação e atualização | Sem Shell / erro |
|---|---|---|
| X-Music, [`StyleXTheme.qml`](../release/repo/style-x-music/StyleXTheme.qml) e [`overlay.py`](../release/repo/style-x-music/overlay.py) | `XDG_RUNTIME_DIR` absoluto; exige schema 1, `roles/appearance` e cada um dos 20 hex; valida string de fonte e limita números no uso. `FileView.watchChanges` com `reload()`. Overlay usa raio de controle 0–48/painel 0–64, spacing .75–1.35, escala .75–1.5, duração 0–1000 antes dos fatores do cliente. Torna a pele Style-X a escolha enquanto há snapshot ativo. | Sem leitura válida, volta às skins originais (System por tokens Ryoku ou a selecionada); seleção do usuário não vira config da Shell. |
| X-IA Go, [`backend/theme.go`](../ryoku/rashin/backend/theme.go) e [`server.go`](../ryoku/rashin/backend/server.go) | Valida schema, 20 papéis, tipo/faixas mínimas da aparência; `design/look/scheme` não são encaminhados pela struct de aparência Go. `/api/theme` serve same-origin e `no-store`, com metadado de wallpaper do backend, não do snapshot. | Sem snapshot válido: tema nomeado → wallpaper opt-in → defaults. |
| X-IA web, [`theme.svelte.ts`](../ryoku/rashin/web/src/lib/state/theme.svelte.ts) e [`app.css`](../ryoku/rashin/web/src/app.css) | Aplica papéis no `documentElement`, inclusive para portais; valida cores, escapa nome da fonte, limita raios 0–128px, densidade/escala .5–2, tempo 0–2000ms, deriva `color-scheme` de cor. Consulta a cada 2 s só visível e no foco/retorno; dedup e sem requisições simultâneas. CSS combina classe e `prefers-reduced-motion`. | Sem daemon alcançável, mantém última aparência aplicada ou defaults CSS iniciais; com daemon alcançável e snapshot inválido, recebe fallback do backend. |
| RyoStore | `import Ryoku.Ui` e `Ryoku.Ui.Singletons`; `Tokens` observa arquivos Ryoku, não esse schema. | Pode seguir paleta base sem o piloto. Não assume que os looks do Style-X alterem simultaneamente as três interfaces. |

### Política de consumo para novos apps

Implemente **um** adaptador por frontend, com fallback completo e todos os papéis tipados; não espalhe leitura de JSON por widgets. Valide schema antes de tocar na interface, aceite campos extras compatíveis e confira cor, número finito/faixa e fonte. Aplique o conjunto válido de uma vez, com update idempotente, sem recriar a árvore, perder foco, reiniciar reprodução ou zerar rascunho. Trate ausência no startup como normal, reaja ao surgimento/substituição atômica/remoção e teste restart/crash. Como v1 não detecta freshness, não invente TTL para arquivos estáveis: defina o que ocorre quando a fonte falha ou desaparece e mantenha fallback local sempre disponível. Config de função, skin alternativa e redução adicional pertencem ao app; não escreva no cache da Shell. Propostas de versão e lease estão na §20, não fazem parte de v1.

## 14. Integração com aplicativos independentes

| Frontend | Integração indicada com o código atual | Evitar |
|---|---|---|
| Quickshell/QML | Disponibilizar `Ryoku.Ui` no import path para primitives compatíveis e resolver snapshot em singleton do próprio aplicativo, como X-Music. Qt Quick Controls pode fornecer a11y e teclas para primitivas ainda não cobertas. Declare runtime, fontes, assets e plugins explicitamente. | Importar `qs.modules.iris.*` como se fosse ABI de distro; `Ryoku.Ui` sozinho não acompanha o snapshot. |
| Qt/QML fora de Quickshell | Usar ponte de arquivo/observação nativa ou outro adaptador local e expor properties ao QML. Antes de importar kit inteiro, audite `Quickshell`, `Quickshell.Io`, shaders e efeitos. Toplevel é a opção usual. | Arrastar um runtime inteiro só para observar um arquivo ou copiar `PanelWindow` para simular blur de desktop. |
| Web/GTK WebKit ou outro CSS | Host/daemon lê e valida arquivo; frontend local consome papéis por API. Aplicar em raiz, inclusive a popup/portal, com fallbacks CSS, fontes instaladas e preferência do sistema. Preservar semântica do toolkit. | Fazer a página depender de acesso a arquivo local pelo navegador, carregar imagem/config sensível só para obter acento ou assumir que cores implicam o mesmo kit. |
| Outra tecnologia | Consumir papéis e métricas resolvidas em adaptador nativo; usar biblioteca nativa para entrada, semântica, foco/diálogo e resto do estilo. | Converter toda preferência interna da Shell em requisito para biblioteca externa. |

Opaco e sólido com o par correto é o fallback nativo **intencional**, não estado de erro. Para transições in-window, use elementos sob o controle do app; aparência, abertura e animação da janela no compositor obedecem outra política. Sempre preserve operação quando a Shell for indisponível, salvo uma funcionalidade declaradamente dependente dela.

## 15. Recursos reutilizáveis e suas dependências

- **Já disponíveis:** 48 tipos e cinco aliases JS no `R/qmldir`, UI/locale em `Ryoku.Ui.Singletons`, e pacote [`ryoku-desktop/payload.sh`](../release/packages/ryoku-desktop/payload.sh) copia módulos para a raiz QML. `R/install.sh` usa a estrutura `Ryoku/Ui`. `Tokens`, `Ink` (contraste), `Spans`, `I18n` e `TimeFormat` são úteis sem estado de configuração da UI do Prism. `Tokens` ainda tem dependência de Quickshell/arquivos Ryoku. Bundle fontes, arte e QSB para os controles que os exigirem; não apenas o `.qml`.
- **Prontos dentro de iRiS, candidatos à extração fora:** tipografia por papel, botão/segmentado, scrubber, placa, scrim, fallback de capa, morph em viewport e mola. Separar tokens e API de entrada do controle, substituir `IrisStyle`, `IrisDesign`, `Appearance`, `Config`, `Translation` e `Directories` por entradas estreitas onde forem usados. `IrisSpring` depende da resolução de motion; a matemática não implica portar o chassi.
- **Dependentes da Shell:** `IrisFrame/IrisReservations`, `IrisState`, `GlobalStates`, `IrisWm`, `IrisCompositorBlur`, `IrisMorphSurface` no modo field-backed, `qs.*` de sessão, PipeWire/MPRIS/Notifications como hosts, serviços de Wallpaper, Tray, atalhos e pins. `Ryoku.Ui.Singletons.Wm` é uma interface neutra com socket/capacidades, `ProfileStore` persiste configuração, `Spawn` inicia processos, `Hotspot` é serviço de domínio; nenhum é token visual.
- **`Ryoku.PluginKit`** tem `GlyphIcon`, `MicroLabel`, `SearchField`, `CornerTicks`, `WaveMeter`, `Card`, `PluginSurface` e `PluginObjectSlot`; use a [ABI de plugins](plugins.md) para plugins. Não tomar sua versão como contrato de app independente, nem misturá-la à biblioteca iRiS.
- **CSS compartilhável por contrato, não por import direto:** estilos e componentes do X-IA demonstram um adaptador; `--paper` ou `--ink` são nomes daquele frontend. A interoperabilidade está na chave v1 e no papel, não no nome de uma classe CSS. RyoStore e X-Music são exemplos de reaproveitamento QML, não de uma árvore comum de componentes.

## 16. Exemplos de utilização fundamentados no código existente

**Composição QML sobre a paleta Ryoku.** A API abaixo existe em [`Btn.qml`](../ryoku/ui/Btn.qml) e [`Entrance.qml`](../ryoku/ui/Entrance.qml); `I18n.tr` é de `Ryoku.Ui.Singletons`. Adaptar o contêiner de foco à tela resultante. Esse trecho **não** lê o snapshot Style-X por conta própria.

```qml
import QtQuick
import Ryoku.Ui
import Ryoku.Ui.Singletons

Entrance {
    id: section
    signal applyRequested()
    property bool canApply: true
    index: 0

    Btn {
        text: I18n.tr("Apply")
        primary: true
        armed: section.canApply
        activeFocusOnTab: armed
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: if (armed) section.applyRequested()
        onAct: section.applyRequested()
    }
}
```

**Par de papéis CSS no contexto X-IA.** Consome a raiz que o adaptador existente popula. O host deve manter defaults para os dois lados do par, inclusive antes da primeira consulta. Use semântica nativa de `<button>`; não aplique isso sobre um `div` sem teclado.

```css
.primary-action {
    background: var(--sun);
    color: var(--on-sun);
}
.primary-action:focus-visible {
    outline: 2px solid var(--theme-outline, currentColor);
    outline-offset: 2px;
}
```

**Seleção e commit.** `I/components/IrisScrubber.qml:30–58,184–274` distingue arraste e `seekRequested`; `I/prism/controls/PrismSlider.qml` distingue `moved` e `committed`. Use a mesma separação para configurações que atingem disco/serviço; mudança visual imediata não precisa gravar a cada frame. `X/IrisDisplayTransaction.qml` exemplifica preview com confirmação reversível; não use confirmação modal para ajustes locais inofensivos.

**Revelação progressiva sem trabalho invisível.** `X/vitals/VitalsPage.qml` monta o painel ativo e `VitalsFeed.qml` conta consumidores. `X/media/IslandMediaState.qml` assina relógio/letras conforme a aba, guarda um cache limitado de capas e não mantém consultas periódicas sem interessados. [`ProductGrid.qml` do RyoStore](../ryoku/apps/ryostore/quickshell/ProductGrid.qml) só inicia a prévia depois de o ponteiro repousar sobre ela; [`ThinkingOrb.svelte` do X-IA](../ryoku/rashin/web/src/lib/fx/ThinkingOrb.svelte) para fora da vista. Adiar trabalho não pode ocultar que algo está carregando nem tornar uma ação permanentemente indisponível.

## 17. Requisitos obrigatórios para novos aplicativos

1. **Aparência resolvida.** Usar a infraestrutura compartilhada; consumir Style-X v1 quando a Shell o fornecer e manter um fallback coerente. Usar pares semânticos para material, contraste e estado; não tomar os valores de uma skin como constantes de toda a família. Verificar temas curados e esquemas. Onde o efeito da Shell não for portátil, o equivalente funcional deve continuar legível.
2. **Consistência sem layout imposto.** Compartilhar material, voz tipográfica, iconografia, degraus de espaço e feedback. Estabelecer hierarquia clara, oferecer organização adequada à tarefa e preservar continuidade geométrica apenas quando há transformação do mesmo objeto.
3. **Entrada e acessibilidade.** Caminho de teclado até toda ação, foco visível, rótulos mesmo para glifo, seleção/inativo/expandido semanticamente expostos, contraste aferido, alternativa a hover e estado final estático em movimento reduzido. Respeitar editor de texto, IME, ordem de leitura, rolagem e acessos assistivos. Diálogos devolvem foco e não deixam ações invisíveis interceptarem entrada.
4. **Redimensionamento e escala.** Conteúdo, labels, navegação e foco não podem depender de tamanho fixo ou de escala 1. Testar janela mínima, fontes grandes, escala de saída e diferentes dimensões; permitir wrap/rolagem e reorganização do secundário sem perder destinos ou seleção.
5. **Localização.** Oferecer pt-BR completo, natural e revisado, inclusive mensagens de erro, estados, confirmações, busca, ajuda, `aria-label` e nomes de ação. Respeitar o catálogo e outros idiomas. Usar frase de origem completa (`I18n.tr` em Ryoku, `Translation.tr` em iRiS, `i18n.T/Tf` em Go), placeholders reordenáveis, locale para números/datas/unidades e preenchimento de `lang`/direção onde aplicável. Não concatenar pedaços traduzidos. Revisar [`i18n.md`](i18n.md), [`X/pt_BR/`](../ryoku/shell/quickshell/inir/port/pt_BR/) e os overrides de catálogo, não editar o agregado gerado. Se o frontend não usa esses módulos, expor locale e fallback equivalentes ao seu stack, sem presumir que o snapshot traduza a UI.
6. **Ciclo de vida e desempenho.** Consumo assíncrono, cancelável ou desduplicado, placeholders honestos, último dado bom com status quando couber. Parar produtores, decodificação/preview e loops sem consumidores ou fora da vista; movimento reduzido e economia não devem cancelar operação funcional. Sem exigir processos, polling, microfone ou efeitos nativos só para igualar estética da Shell.

## 18. Práticas recomendadas

- Escolher componente existente pela semântica e não pelo visual isolado; aproveitar `Btn`, `Field`, `Seg`, `CardColumns`, `Entrance` ou controle Qt equivalente antes de criar um novo kit. Testar controle reutilizado nas mesmas condições de acessibilidade do próprio código.
- Preservar foco/seleção nas atualizações; debouncing limitado em busca e I/O, delegates reaproveitáveis, decodificação pela resolução necessária, overlay/transições apenas visíveis. X-Music limita lista/cache e agrupa escrita de volume; RyoStore mede intenção antes do preview; isso não define valores universais.
- Preferir animação de propriedades do scene graph/transform locais a mascarar janela inteira; evitar overshoot em cor, foco ou hit test. Verificar estabilidade do tempo de frame na área afetada, não só FPS médio. Verificar repouso, navegação, troca de tema e janelas concorrentes com imagem/vídeo.
- **Liberdade de composição:** definir navegação, quantidade de colunas, trilho, hero, densidade local, visualização de dados e ferramentas conforme tarefa. Um launcher de jogos, um player e um gerenciador de arquivos podem usar o mesmo material e papéis com estruturas distintas. Arte de conteúdo pode ser expressiva; área de controle mantém legibilidade e coerência.

## 19. Práticas que deverão ser evitadas

- Copiar hex, uma imagem de vidro, raio ou duração de um único tema como uma propriedade de marca fixa. Forçar vidro, sombra ou uma paleta invertida mesmo quando o Design os recusa.
- Incluir serviços da Shell, captura global, `GlobalStates`, modais do compositor ou layer-shell se um controle local resolve a função. Publicar config inteira, dados de usuário, imagem privada ou logs para sincronizar aparência.
- Ligar dois corpos com um pescoço, animar dois backdrops do mesmo objeto ou manter a origem antiga clicável quando o controle já mudou de lugar. Aplicar a geometria de Dock/Ilha a telas sem relação com elas.
- Substituir escolha funcional por cor, depender de tooltip/hover, esconder foco, usar apenas ícone sem nome ou injetar anúncios de progresso a cada frame. Não confundir erro de rede, vazio, sem permissão e dado antigo.
- Tratar um exemplo histórico de PT-BR parcial, atalhos incompletos, ausência de RTL ou loop sem gate como comportamento desejado. Não reescrever função ou ignorar preferência só para obter uma aparência idêntica.

## 20. Limitações e oportunidades de evolução

**Maturidade observada:** fundação madura no piloto para efeitos, temas e superfícies internas; interoperabilidade útil mas parcial em dois aplicativos; bibliotecas públicas/privadas com semântica e dependências diferentes. Não existe `CodeZero.Ui`, um esquema completo de superfícies externas ou uma API pública para importar o `IrisStyle` do processo da Shell.

| Candidato para discussão, não implementado | Benefício | Custo ou risco |
|---|---|---|
| Kit mínimo `CodeZero.Ui` independente do runtime da Shell | Reutilizar primitives de `Ryoku.Ui` com tokens resolvidos por adaptador; começar com tipografia/placa, botão, campo, segmentado, scroll edge e entrada. Conservar import de Ryoku quando sua identidade e interação já bastam, em vez de duplicar tudo. | Separar QML que usa Quickshell, assets/shaders e APIs privadas; revisar teclado, a11y, tradução e performance por componente. `IrisButton`, `IrisScrubber`, `IrisSpring` e scrim têm mais trabalho que primitives Qt sem estado. |
| Contrato semântico versionado antes de um kit amplo | Especificar unidades/tipos/defaults, conjunto de papéis e pares focus/hover/press/disabled/warning, camadas, relação entre `spacing/scale` e ladder, modos claro/escuro/Ink, motion semântico e política de atualização. Facilita QML/CSS/outros. | Campos novos devem ser opcionais nos leitores antigos se aditivos; alteração incompatível → schema novo, com migração explícita. Contrato de dados e biblioteca têm versões independentes. Não exportar curva/material até ter consumidores que testem a semântica. |
| Robustez de publicação | Testar documento ausente, JSON inválido/truncado, substituição atômica, schema futuro, valores extremos, fonte ausente, restart e perda do produtor; avaliar owner/sessão/lease quando for necessário distinguir crash de tema estável, saída específica só sob demanda real. | Se houver heartbeat, tem custo; expirar apenas por idade invalida temas estáveis. Manter v1 compatível e definir precedência app/Shell/sistema; não alternar flashes durante desconexão. |
| Distribuição e compatibilidade | Módulo instalável em import path QML, dependências declaradas (Qt/Quickshell, fonts/QSB), manifesto e matriz de compatibilidade; adaptador CSS distribuído à parte, fixtures de temas por versão. | App continua inicializando sem Shell; Shell não passa a depender de um app. Evitar import cycles, patches em código gerado e update de aparência acoplado ao release de cada aplicativo. |

**Não confirmado nesta revisão:** paridade visual de todo tema e de terceiros entre QML, CSS e plataformas; contraste medido sob todos os efeitos; desempenho real em GPU/software, bateria e diferentes monitores; comportamento em execução do watcher, reinícios e fallback em todo ambiente; suporte universal a teclado/leitor de tela/RTL e redução de movimento. X-IA ainda declara HTML `lang="en"` e tem strings literais; X-Music QML tem inglês literal na Palette/overlay. O catálogo fr/en de um frontend Ryotunes distinto não prova pt-BR do nativo. Descrições que o RyoStore recebe externamente podem ficar no idioma original. Não se confirmou quais extensões de terceiros já instaladas fazem parte de cada ambiente nem a identidade integral do worktree com a pré-release. O inventário de recursos é de fonte; cronogramas de execução e QA publicados não são novas medições.

## 21. Checklist de conformidade visual

Obrigatório para homologar cada novo aplicativo. Registre a revisão e o ambiente, as telas e dimensões avaliadas, o backend visual, o comportamento em tema/ausência de Shell e as exceções justificadas. Marque um item só com evidência; `não aplicável` requer motivo.

- [ ] Utilização da infraestrutura de tematização compartilhada.
- [ ] Compatibilidade com todos os estilos disponíveis.
- [ ] Adaptação dinâmica às mudanças de tema.
- [ ] Reutilização dos componentes gráficos existentes quando aplicável.
- [ ] Reutilização dos sistemas de animação.
- [ ] Consistência de materiais e superfícies.
- [ ] Consistência de tipografia e iconografia.
- [ ] Hierarquia visual clara.
- [ ] Organização adequada das funcionalidades.
- [ ] Ausência de propriedades visuais fixas incompatíveis com os temas.
- [ ] Comportamento adequado em diferentes dimensões de janela.
- [ ] Navegação e acessibilidade.
- [ ] Tradução refinada para português brasileiro.
- [ ] Desempenho e consumo de recursos adequados.
- [ ] Preservação da identidade visual da Style X.
- [ ] Funcionamento adequado quando a Shell estiver indisponível, quando aplicável.

Matriz mínima: esquemas Dark/Light/Ink/Auto, papel de parede claro, escuro ou indisponível, temas e Looks da revisão alvo, com e sem translucidez e fonte opcional, tema alterado em janela aberta, saída desconectada onde aplicável, texto maior em janela estreita e teclado/entrada assistiva. Cobrir foco, reversão, camada aberta/fechada, estado vazio e falhas. Para efeitos dependentes do compositor, registre qual fallback apareceu em vez de marcar blur como presente sem evidência.

## 22. Referências técnicas e licenciamento

- **Base e montagem:** [iNiR `Appearance.qml`](https://github.com/snowarch/iNiR/blob/8b5f92a763f02a39f9081675cca7abef5f6832f8/modules/common/Appearance.qml), [iRiS `IrisStyle.qml`](https://github.com/snowarch/inir-hub/blob/d3808141bf8eb714961bded9304d9392557692c4/families/iris/style/IrisStyle.qml), [catálogo iRiS](https://github.com/snowarch/inir-hub/blob/d3808141bf8eb714961bded9304d9392557692c4/families/iris/settings/IrisThemes.qml), [componentes iRiS](https://github.com/snowarch/inir-hub/blob/d3808141bf8eb714961bded9304d9392557692c4/families/iris/components/qmldir), [montador](../release/repo/assemble-style-x.sh), [runbook](style-x-release-runbook.md). Abertura integrada de notificações: [1.0.3-1](../release/repo/platform/1.0.3-1.txt); Central de Mídia: [1.0.2-1](../release/repo/platform/1.0.2-1.txt); X-Music/X-IA: [piloto 2.33.87-9](../release/repo/style-x-pilot/2.33.87-9.txt) e [versões dos apps](../release/repo/style-x-pilot/2.33.87-9.apps.tsv). As receitas de [X-Music](../release/repo/style-x-music/PKGBUILD) e o [README web do X-IA](../ryoku/rashin/web/README.md) separam base do app da sincronização Code-Zero. Veja também [Ryoku theming](theming.md), [UI/UX base](ui-ux.md) e [RyoStore](store.md).
- **Licenças e créditos:** [`NOTICE`](../NOTICE#L19-L62) rastreia Ryoku (GPLv3), motion/blobs derivados de Caelestia (GPLv3), origem iNiR e trechos/arte/mídia iRiS usados pelo port. iNiR tem termos adicionais §7: preservar NOTICE e atribuição `Based on iNiR by snowarch (https://github.com/snowarch/inir)` no README e nos créditos pertinentes, marcar a versão modificada e não presumir direito à marca/logo/Kira. Consultar [LICENSE/NOTICE do pin iNiR](https://github.com/snowarch/iNiR/tree/8b5f92a763f02a39f9081675cca7abef5f6832f8#license). iRiS declara GPL-3.0-only em seu [manifesto](https://github.com/snowarch/inir-hub/blob/d3808141bf8eb714961bded9304d9392557692c4/families/iris/hub.json); a licença MIT do Hub para seu próprio código não relicencia a família. `inir-accel` 0.1.6 é LGPL-3.0-only; [código correspondente](https://github.com/snowarch/inir-accel/tree/bf17b75e8a0500935f01ca7a0784570755ac325e). Fontes distribuídas como Roboto Flex, Gabarito e Oxanium têm avisos OFL próprios. Confirmar termos de Qt/Quickshell, cada Design, plugin, fonte, artwork, shader e componente antes de distribuir.
- **Para extração futura:** mantenha proveniência por arquivo, SPDX e avisos no pacote e acesso ao fonte correspondente de partes copyleft. Propriedades de um contrato e conceitos de geometria documentados não autorizam relicenciar código, marcas ou assets. Não assumir que um módulo de uso comum possa ser publicado sob MIT sem examinar as dependências e derivações.
