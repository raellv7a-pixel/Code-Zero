# Atualizações do Style-X

O [canal assinado do Code-Zero](https://github.com/raellv7a-pixel/Code-Zero/releases) distribui a Style-X para Arch/CachyOS. Quando uma versão exige outro supervisor, ela instala `ryoku-style-x-pilot` e `ryoku-shell` juntos.

## Na shell

Abra **Configurações › Atualizações**. A página mostra a versão instalada, consulta o canal e apresenta as notas da versão assinada. Por padrão, a consulta é feita a cada hora e uma notificação dá acesso à mesma página. É possível mudar a frequência ou desativar os avisos sem mexer na configuração de atualização do sistema.

**Instalar atualização** solicita autorização do sistema e instala somente a versão exibida. Depois, **Reiniciar shell** aplica a nova interface sem logout e sem reiniciar o Hyprland. O canal não faz `pacman -Syu`, não baixa dependências ou scripts remotos e não altera `/etc/pacman.conf`, o repositório local `[ryoku]`, atalhos ou preferências. Outros pacotes seguem seu próprio fluxo. É normal a versão do piloto instalado ficar à frente da cópia no repositório local.

Quem está na `2.33.87-11` precisa primeiro da ponte `2.33.87-12`. Reinicie a
shell depois de instalar a ponte e consulte novamente no Prism: a
`2.33.87-13` é a atualização que instala o novo supervisor. Depois dela,
**Reiniciar shell** reinicia somente o serviço de usuário, sem reiniciar o
Hyprland. Se a duplicação antiga impedir o Prism de voltar, siga o caminho
alternativo nas notas da ponte: revise a saída de `code-zero-update check`,
autorize exatamente a tag e o digest mostrados e reinicie o serviço somente
depois de confirmar a instalação.

Quem já tem a `2.33.87-13` ou uma versão posterior recebe as próximas
atualizações pelo Prism normalmente. Em GitHub Releases, **Latest**
continua mostrando a `-12` para os clientes antigos; as novas versões
oficiais aparecem como pré-releases públicas. O Prism só oferece uma
versão depois de conferir seu manifesto assinado e a publicação do lote.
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

## Para publicar

**Mantenedores e sessões futuras:** sigam o [manual operacional de releases do Style-X](style-x-release-runbook.md). Ele define como testar o pacote exato no DP-2, promover o lote aprovado sem reconstruí-lo, verificar a versão instalada e recuperar a shell sem desativar assinaturas.
