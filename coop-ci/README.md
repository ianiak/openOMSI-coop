# Cooperativo CI — V3-dev2.1

Importa os arquivos conhecidos do Cooperativo de C:\OpenOMSI-dev para um clone limpo do fork no commit a0d21fcb005ab2f93e0701429262a6da8a0ae1d1, branch cooperativo. A lista vem dos ZIPs históricos e dos arquivos da PR walker. Não copia target, data, jogos, mapas, logs ou perfis. Alterações manuais fora da lista precisam de revisão adicional.

Antes de publicar: confirme autorização para redistribuir todos os O3D, PNG e sons do mod. O código upstream é AGPL-3.0-only. Preserve LICENSE e avisos. O workflow inclui o source.zip do commit compilado. Não publique assets sem licença adequada.

Desative os workflows herdados desnecessários em Actions; configure cooperativo como branch padrão e habilite o workflow Cooperativo - Windows x64. Executa a cada push, manualmente e verifica upstream/main a cada 6h. Faz merge em checkout temporário sem push; conflitos ou falhas de compilação interrompem a execução. Build existente para o mesmo par de SHAs é reaproveitado em verificações agendadas enquanto o artifact existir. Para integrar definitivamente, faça merge de upstream/main localmente e revise antes de push.

O resultado é um pacote experimental de atualização Windows x64 para instalação existente, não instalador completo. Baixe em Actions > execução bem-sucedida > Artifacts. A marca -prcoop usa a regra de exclusão de atualizações oficiais da base original; verifique a proteção nas novas revisões. Não substitua uma instalação oficial; preserve data, textures e backups. Ambos os jogadores devem usar o mesmo build. O workflow não publica Releases nem roda testes de gameplay.
