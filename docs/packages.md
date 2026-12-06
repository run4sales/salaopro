# Pacotes e combos

## Acesso
- Menu **Operação → Pacotes e combos**: catálogo, criação, edição, inativação e venda.
- **Pacotes de clientes**: selecionar cliente, conferir saldos e registrar consumo ou entrega.
- **PDV → Vender pacote** e **Ficha do cliente → Pacotes** reutilizam a mesma venda.
- Em comandas de agendamentos: selecionar profissional e **Usar pacote** em cada item de quantidade 1.

## Regras
- Combo avulso, sem recorrência Asaas e sem relação com a assinatura do sistema.
- Preço, nome, quantidade e preço avulso são preservados na compra; editar catálogo não reprecifica contratos.
- Comissão nasce no consumo sobre o preço avulso preservado, usando configuração individual do profissional; profissionais com diária não recebem comissão percentual adicional.
- Produtos podem ser retirados posteriormente; estoque baixa na entrega e retorna em estorno. Compra não reserva estoque físico.
- Compra registra receita uma vez; consumo usa registros oficiais de valor financeiro zero e base de comissão separada.
- Saldo, estoque, vendas, comissão e histórico são escritos em transações com locks e pedidos idempotentes.
- Compras parcialmente consumidas exigem estornos antes de cancelamento. Consumo de comanda paga fica protegido; comanda aberta cancelada reverte seus consumos.
- Permissões: gestores operam pacotes; funcionários não acessam a gestão geral.

## Limites desta entrega
- Compra integralmente recebida; sem parcelamento de recebíveis, carteira ou taxas de maquininha no formulário próprio de pacote.
- Produtos têm registro de entrega, sem comissão adicional de varejo definida nesta etapa.
- Comanda mista com pacote não usa fechamento a prazo; o pagamento integral de itens avulsos permanece disponível.
- Sem agendamento futuro automático: consumir no atendimento pela comanda ou registrar na ficha.
- Frontend não publicado nesta rodada.

## Verificação
- 35 testes JS passaram, incluindo regressão de abertura atômica de comandas.
- `psql -X -f tests/packages-db.sql`: executa corpos das funções publicadas em tabelas temporárias, com rollback. Cobertura: preço R$250, avulso R$100/comissão R$40, retries, caixa, estoque na entrega, saldo, cancelamento, estorno e isolamento. Nenhum dado de cliente real é alterado.
- Playwright: catálogo, editor, venda, ficha/saldos e entrega em desktop 1459×937 e mobile 390×844, com respostas simuladas; sem erro JavaScript ou overflow horizontal.
- Compra/consumo completos com autenticação real não verificados: criação do usuário temporário retornou HTTP 500 no serviço de acesso. Os testes simulados não substituem essa validação.
