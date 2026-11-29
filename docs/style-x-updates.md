# Atualizações do Style-X

O [canal assinado do Code-Zero](https://github.com/raellv7a-pixel/Code-Zero/releases) distribui a Style-X para Arch/CachyOS. Quando uma versão exige outro supervisor, ela instala `ryoku-style-x-pilot` e `ryoku-shell` juntos.

## Na shell

Abra **Configurações › Atualizações**. Em **Status**, o cartão mostra a situação da Style-X, a última verificação válida e a ação pertinente: verificar, recuperar uma instalação interrompida ou reiniciar a shell. Se houver pacotes disponíveis, revise o plano antes de clicar em **Instalar**. Durante o download, o progresso conta os pacotes já verificados; a consulta e a aplicação dos pacotes não exibem uma porcentagem estimada.

**Preferências de atualização** reúne frequência das consultas e avisos. As notas da versão e a revisão de configurações pessoais ficam em seções próprias. **Instalar** solicita autorização e aplica somente o plano exibido; o canal não faz `pacman -Syu` nem altera `/etc/pacman.conf` ou o repositório local `[ryoku]`. **Reiniciar shell**, quando necessário, aplica a interface sem logout e sem reiniciar o Hyprland.

Quem está na `2.33.87-11` precisa primeiro da ponte `2.33.87-12`. Reinicie a
shell depois de instalar a ponte e consulte novamente no Prism: a
`2.33.87-13` é a atualização que instala o novo supervisor. Depois dela,
**Reiniciar shell** reinicia somente o serviço de usuário, sem reiniciar o
Hyprland. Se a duplicação antiga impedir o Prism de voltar, siga o caminho
alternativo nas notas da ponte: revise a saída de `code-zero-update check`,
autorize exatamente a tag e o digest mostrados e reinicie o serviço somente
depois de confirmar a instalação.

Quem já tem a `2.33.87-13` recebe a candidata assinada `2.33.87-14` quando
ela for publicada. Essa ponte instala o atualizador da plataforma sem trocar
o supervisor nem exigir pacotes novos. Depois de reiniciar a shell, as futuras
releases `code-zero-*` mostram a lista exata de pacotes, as opções e uma etapa
separada para mudanças em configurações pessoais. **Latest** continua em
`-12` para clientes antigos. Consulte o [manual da plataforma](code-zero-platform-updates.md).
Uma consulta incompleta ou inválida é erro, não confirmação de que a
shell está em dia.

Se ainda não há piloto ou a página de Atualizações não está disponível,
siga o [primeiro acesso do manual](style-x-release-runbook.md#primeiro-acesso-ou-adoção-tardia).
Quem chega mais tarde também passa pela `-12` e pela `-13` antes de
receber versões posteriores. Não instale uma pré-release avulsa no
lugar da sequência assinada.

Em caso de falha do piloto, `ryoku-shell bar runtime embedded` é a recuperação
manual. A Style-X nunca troca para a versão embutida por conta própria. Para
reparar os pacotes, use o par compatível assinado, na mesma transação e sem
desativar nenhuma verificação. Não volte a uma versão que recarrega pela
rotina legada; o atualizador não faz downgrade.

## Aplicativos nativos

Quando um lote assinado oferecer novos apps, **Aplicativos nativos** aparecerá em **Prism › Atualizações**. As opções começam desmarcadas. Selecione os apps desejados e revise as demais alterações do plano antes de autorizar. A instalação exclusiva de um app não exige reiniciar a shell.

## Menu de Aplicativos

Na Style-X, toque **Super** ou clique no botão de aplicativos da Dock para
abrir o catálogo. Use as setas e **Enter** para navegar e abrir. Digitar
inicia a busca; **Esc** limpa a consulta antes de fechar o menu.

Para organizar, abra o menu de contexto de um aplicativo ou pasta (botão
direito ou **Shift+F10**). Os favoritos do menu não alteram a Dock. Arraste
um aplicativo sobre outro no catálogo para criar uma pasta virtual. Excluir
a pasta não desinstala seus aplicativos.

Em **Prism › Teclas e aplicativos › Menu de Aplicativos**, altere a grade ou
lista, a ordem do catálogo, os favoritos e as pastas, ou restaure aplicativos
ocultos. Ocultar é uma preferência visual do menu e da sua busca, não um
bloqueio de execução nem uma alteração no arquivo do aplicativo.

## Para publicar

**Mantenedores e sessões futuras:** sigam o [manual operacional de releases do Style-X](style-x-release-runbook.md). Ele define como testar o pacote exato no DP-2, promover o lote aprovado sem reconstruí-lo, verificar a versão instalada e recuperar a shell sem desativar assinaturas.
