**Psiu 1.8.7**: catches up with what changed in Claude Code.

- Moving a conversation to the background (`←` or `/background`) no longer leaves a second session stuck on "working": only the one that goes on shows, in its real state.
- Clicking a background session brings forward the terminal showing it or, if none is, the terminal where Claude Code is open. If Claude Code isn't open in any terminal, nothing may open.
- Pressing Esc, in the middle of a reply or on a permission or question, updates Psiu right away (Claude Code 2.1.335 or later).
- A reply cut short by an API error no longer leaves Psiu working: the session stops and its summary shows the error.
- The empty sessions the agents view keeps ready no longer show up, and a subagent at work after Claude's reply stays as "background".

**Install or update:** download `Psiu.dmg` and drag Psiu into Applications, replacing the old one. Psiu adds the new hooks by itself; if Esc has no effect in a session that was already open, restart that session.

---

**Psiu 1.8.7**: acompanha o que mudou no Claude Code.

- Mandar uma conversa para o segundo plano (`←` ou `/background`) não deixa mais uma segunda sessão presa em "trabalhando": só aparece a que continua, no estado real.
- Clicar numa sessão em segundo plano traz para a frente o terminal que a mostra ou, se nenhum mostra, o terminal onde o Claude Code está aberto. Se o Claude Code não estiver aberto em nenhum terminal, pode não abrir nada.
- Apertar Esc, no meio de uma resposta ou numa permissão ou pergunta, atualiza o Psiu na hora (Claude Code 2.1.335 ou mais novo).
- Uma resposta interrompida por erro de API não deixa mais o Psiu trabalhando: a sessão para e o resumo mostra o erro.
- As sessões vazias que a lista de agentes deixa prontas não aparecem mais, e um subagente trabalhando depois da resposta do Claude continua como "segundo plano".

**Instalar ou atualizar:** baixe o `Psiu.dmg` e arraste o Psiu para Aplicativos, substituindo o antigo. O Psiu adiciona os hooks novos sozinho; se o Esc não fizer efeito numa sessão que já estava aberta, reinicie essa sessão.
