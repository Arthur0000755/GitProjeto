# AG Vexa Windows Optimizer — Manual

Módulo do AG Vexa Toolkit para **preparação pós-formatação** e otimização
**segura e reversível** do Windows 10/11. Fica no HD em
`AGVexa/windows-optimizer/` e roda no Windows do cliente, sem instalar nada.

> **Situação desta versão (0.1.0):** autoteste aprovado no Windows 10 Enterprise
> LTSC (build 17763), como administrador e como usuário comum (ver
> `relatorio-de-validacao.md`). O ciclo real aplicar/reverter (`-CicloReal`) e os
> testes W‑1 a W‑13 ainda devem ser feitos numa VM antes do uso em clientes.

## 1. O que ele faz e o que NUNCA faz

Faz: diagnóstico (inclusive saúde do disco, bateria, memória, eventos de erro,
dispositivos com problema e atualizações); avaliação prévia; até 6 ajustes
documentados e reversíveis (4 visuais por usuário, 2 de plano de energia); saúde
do sistema guiada (chkdsk /scan, DISM, SFC) com confirmação; medição de desempenho
antes/depois; listas para revisão manual (inicialização, serviços/tarefas de
terceiros, apps da Loja); relatório local; reversão.

**Nunca:** desativa Microsoft Defender, Firewall, Windows Update, UAC ou
BitLocker; desativa paginação, restauração do sistema ou otimização/TRIM de SSD;
remove aplicativos; exclui arquivos; usa listas genéricas de "serviços
desnecessários"; baixa ou executa nada da internet; altera a política de
execução de forma permanente; promete ganhos de FPS/RAM/velocidade.

## 2. Como iniciar

**Mais simples:** na raiz do HD, dê duplo clique em **`ABRIR-OPTIMIZER.cmd`**. Ele pede a
permissão de administrador (clique em **Sim**) e abre o menu. Se a permissão for negada,
abre mesmo assim, com menos informações. Antes, entre na conta que o cliente vai usar.

Pelo PowerShell (alternativa):

1. Faça login **na conta que o cliente vai usar** (os ajustes visuais valem por usuário).
2. Abra o PowerShell (para ler BitLocker/Secure Boot/TPM: "Executar como administrador").
3. Execute (a política *Bypass* vale **só para este processo**):
   ```powershell
   cd E:\AGVexa\windows-optimizer        # letra do HD do toolkit
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\AGVexa-Optimizer.ps1
   ```
4. Se os arquivos vieram por download/zip e o Windows bloquear:
   `Get-ChildItem -Recurse | Unblock-File` (somente nesta pasta, conferida).

## 3. Menu

```
AG VEXA WINDOWS OPTIMIZER
1 — Diagnóstico do computador      (somente leitura)
2 — Otimização conservadora        (recomendada para clientes)
3 — Otimização de desempenho       (hardware limitado)
4 — Personalizar ajustes           (escolha item a item)
5 — Programas de inicialização     (revisão com o cliente)
6 — Relatório técnico              (HTML local)
7 — Desfazer alterações            (usa o backup da sessão)
8 — Saúde do sistema               (disco, DISM e SFC com confirmação)
9 — Medir desempenho               (antes e depois do serviço)
0 — Sair
```

Ordem sugerida num atendimento: **1** (diagnóstico) → **9 Antes** → **8** (saúde) →
**5** (inicialização, com o cliente) → **2** (ajustes, se autorizado) → reiniciar,
esperar 5 minutos → **9 Depois** → **6** (relatório).

## 4. Perfis

| Ajuste | Conservador | Desempenho | Admin | Reversão |
|---|---|---|---|---|
| Animação ao minimizar/maximizar janelas (SPI_SETANIMATION) | ✔ | ✔ | não | valor anterior salvo |
| Efeitos de animação do Windows (SPI_SETCLIENTAREAANIMATION) | — | ✔ | não | idem |
| Animação de menus (SPI_SETMENUANIMATION) | — | ✔ | não | idem |
| Efeitos de transparência (HKCU…\Themes\Personalize) | — | ✔ | não | recria/remove exatamente o estado anterior |
| Plano "Alto desempenho" — **só desktop**, se existir | — | ✔ | não | GUID do plano anterior |
| Plano "Equilibrado" — **só notebook** | ✔ | ✔ | não | GUID do plano anterior |
| Recomendações (inicialização, limpeza, Windows Update, SFC/DISM) | ✔ | ✔ | — | nada é alterado |
| Listas: apps da Loja, serviços e tarefas de terceiros | — | ✔ | — | somente leitura |

**Personalizado:** o técnico vê, para cada ajuste, o que muda, benefício,
riscos, se exige administrador e como reverter, e escolhe os números.

## 5. Fluxo de aplicação (Invoke-AGVexaOptimization)

Padrão = simulação. Com `-Aplicar`:
1 permissões → 2 compatibilidade → 3 diagnóstico → 4 estado atual (plano) →
5 backup específico → 6 ponto de restauração (melhor esforço) → 7 exibir
propostas → 8 confirmação (digitar **APLICAR**) → 9 aplicar só o aprovado →
10 verificar cada item (falha = erro, nunca "sucesso") → 11 relatório → 12 reversão disponível.

Idempotente: o que já está no valor desejado aparece como `JA_APLICADO` e não é reaplicado.

## 5a. Diagnóstico ampliado (opção 1, somente leitura)

| Item | O que mostra | Observação |
|---|---|---|
| Saúde do disco | temperatura, desgaste (%), horas ligado, erros de leitura/escrita não corrigidos, aviso de falha do SMART | requer administrador; nem todo disco informa todos os campos |
| Bateria | capacidade atual × original (%), ciclos de carga | dados vêm do firmware; alguns notebooks não informam |
| Memória | pentes por slot (GB, MHz, fabricante, modelo) e slots livres | ajuda a orçar upgrade |
| Eventos (30 dias) | desligamentos inesperados, telas azuis, erros de disco, erros de hardware (WHEA) | só quantidade e data; mensagens não são gravadas |
| Dispositivos | itens com problema no Gerenciador de Dispositivos, com o motivo em português | ex.: "driver não instalado (código 28)" |
| Atualizações | data da última atualização instalada | alerta acima de 45 dias |

Alertas que pedem atenção antes de qualquer outro serviço: aviso de falha do SMART,
erros de disco não corrigidos, muitos desligamentos inesperados ou telas azuis.
Nesses casos, **faça backup dos dados do cliente primeiro**.

## 5b. Saúde do sistema (opção 8)

Executa as ferramentas do próprio Windows, uma de cada vez, com explicação e
confirmação. Exige PowerShell como administrador.

| Etapa | Comando | Altera algo? | Tempo |
|---|---|---|---|
| 2/5 Disco do sistema | `chkdsk C: /scan` | não (verificação online; **nunca** usa /f ou /r) | 2–15 min |
| 3/5 Imagem do Windows | `DISM /Online /Cleanup-Image /ScanHealth` | não | 5–20 min |
| 4/5 Reparo da imagem | `DISM /Online /Cleanup-Image /RestoreHealth` | sim — só se a etapa 3 indicar dano reparável; pede a palavra **REPARAR**; pode baixar arquivos do Windows Update | 10–30 min |
| 5/5 Arquivos do sistema | `sfc /scannow` | sim — substitui arquivos protegidos corrompidos pela cópia original | 10–30 min |

No menu, "1 = só verificar" faz apenas as etapas 2 e 3. A saída completa de cada
ferramenta fica na sessão (`saude-*.log`) e o resumo em `saude.json`. Resultado
que o script não reconhece aparece como **VER_LOG** (leia o log), nunca como sucesso.
Problemas de disco encontrados **não** são reparados pelo Optimizer: faça backup e
decida com o cliente.

## 5c. Medição de desempenho (opção 9)

Mede, sem alterar nada: tempo da última inicialização (registrado pelo próprio
Windows; requer administrador), CPU e memória em repouso (60 s), processos e
programas ativos na inicialização. Grava em `C:\ProgramData\AGVexa\Optimizer\medicoes\`.
Na medição "Depois", mostra a comparação com a última "Antes" (verde = menos
tempo/uso). Para comparar de forma justa, siga a seção 7. O relatório (opção 6)
inclui a comparação.

## 6. Interpretar os resultados

| Status | Significado |
|---|---|
| PROPOSTO | será alterado se você confirmar |
| JA_APLICADO | já está no valor desejado |
| NAO_APLICAVEL | não se aplica (ex.: plano de desktop num notebook; requer admin) |
| RECOMENDACAO | ação manual para o técnico |
| ERRO | não foi possível ler; nada será feito com esse item |
| APLICADO_E_VERIFICADO | alterado e conferido |
| FALHOU | não alterado ou não conferido — veja o detalhe |

Inicialização — categorias (heurística por nome, **só orienta**): *Segurança — NÃO desabilitar*,
*Driver/hardware — manter*, *Sincronização/backup — confirmar com o cliente*,
*Opcional — candidato a desabilitar (com o cliente)*, *Revisar com o cliente*.
Desabilitar é sempre manual: Gerenciador de Tarefas > Aplicativos de inicialização
ou Configurações > Aplicativos > Inicialização.

## 7. Medir desempenho antes e depois (comparável)

1. Notebook **na tomada**; Windows Update concluído; use **Reiniciar** (não "Desligar",
   que pode usar a inicialização rápida e não registrar o tempo de boot).
2. Aguarde 5 minutos após o login (tarefas pós-inicialização) e não abra programas.
3. Menu **9 → Antes** (PowerShell como administrador, para ler o tempo de inicialização).
4. Faça o serviço, reinicie, espere 5 minutos e use **9 → Depois** nas mesmas condições.
   Se quiser mais precisão, repita a medição "Depois" após mais uma reinicialização.
5. A comparação aparece na tela e no relatório (opção 6). Registre em `testes-finais.md`.
   Não prometa números ao cliente: as medições variam.

## 8. Reverter

Menu 7, ou:
```powershell
.\Restore-AGVexaSettings.ps1 -Listar
.\Restore-AGVexaSettings.ps1 -Sessao ultima          # pede para digitar RESTAURAR
.\Restore-AGVexaSettings.ps1 -Sessao <nome> -WhatIf  # só mostra
```
Backups ficam no próprio computador: `C:\ProgramData\AGVexa\Optimizer\sessoes\`.
Não contêm dados pessoais. Podem ser apagados quando o cliente não precisar mais da reversão.

Privacidade: nome do computador, usuário, número de série e chave do produto
**não** são registrados (exceto com `-IncluirIdentificadores`, mediante autorização).

## 9. Plano de testes em Windows (pendente)

Ambiente: VM Windows 11 e VM Windows 10 (ou PC de laboratório), **não** cliente.

| ID | Teste | Como | Esperado |
|---|---|---|---|
| W-1 | Sintaxe | `.\tests\Invoke-AGVexaSelfTest.ps1 -SyntaxOnly` | 0 falhas |
| W-2 | Autoteste sem privilégios | PowerShell comum: `.\tests\Invoke-AGVexaSelfTest.ps1` | 0 falhas; nada alterado |
| W-3 | Autoteste com privilégios | PowerShell admin, mesmo comando | 0 falhas; Secure Boot/BitLocker/TPM lidos |
| W-4 | Pester | `Invoke-Pester .\tests\AGVexa.Optimizer.Tests.ps1` (Pester 5 no laboratório) | todos passam |
| W-5 | Modo análise | opções 1, 2/3 e responder "não" | nenhum valor muda |
| W-6 | Simulação | `Invoke-AGVexaOptimization.ps1 -Perfil Desempenho` | plano exibido; nada alterado |
| W-7 | WhatIf | `... -Aplicar -WhatIf` | nada alterado |
| W-8 | Aplicar + reverter | `.\tests\Invoke-AGVexaSelfTest.ps1 -CicloReal` (VM) | valores voltam aos originais |
| W-9 | Execução repetida | aplicar 2× | 2ª vez: tudo `JA_APLICADO` |
| W-10 | Erros | executar sem permissão de escrita em ProgramData; catálogo corrompido | mensagem clara, código ≠ 0, nada alterado |
| W-11 | Relatórios | opção 6 | HTML/MD abrem; sem dados pessoais |
| W-12 | Notebook × desktop | VM com bateria simulada ou notebook real | plano de energia correto por tipo |
| W-13 | PowerShell 5.1 e 7 | repetir W-2 em ambos | iguais |
| W-14 | Saúde do sistema (só verificar) | opção 8 → 1, como administrador | chkdsk e DISM executam; resultados reconhecidos (não VER_LOG); nada reparado |
| W-15 | Saúde do sistema (reparo) | opção 8 → 2 numa VM | SFC executa; DISM RestoreHealth só se a verificação indicar dano |
| W-16 | Medição antes/depois | opção 9 Antes, reiniciar, opção 9 Depois | comparação exibida e incluída no relatório |
| W-17 | Diagnóstico ampliado | opção 1 como administrador, num notebook | disco, bateria, memória, eventos, dispositivos e atualizações preenchidos |

Versões efetivamente testadas: **nenhuma até o momento.** Atualize esta linha após os testes.
