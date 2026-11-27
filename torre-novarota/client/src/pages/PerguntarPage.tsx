import {
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  GenieChatInput,
  useGenieChat,
} from '@databricks/appkit-ui/react';
import { ConversaGenie } from '../lib/conversa-genie';

const PERGUNTAS_DO_DIRETOR = [
  'Quais unidades estão estourando o SLA agora, e desde quando?',
  'Por que o CD01 está atrasando?',
  'Quanto custa entregar em cada unidade, e as parceiras estão cumprindo o contrato?',
  'Tem motorista dando baixa sem entregar?',
];

export function PerguntarPage() {
  const chat = useGenieChat({ alias: 'default' });
  const ocupado = chat.status === 'streaming' || chat.status === 'loading-history';

  return (
    <div className="space-y-4 max-w-5xl mx-auto">
      <div>
        <h2 className="text-xl font-semibold">Perguntar</h2>
        <p className="text-sm text-muted-foreground">
          Pergunte em português ao agente NovaRota · Diretoria. Hoje é 01/11/2026, e o período vai de 01/08 a 31/10/2026.
        </p>
      </div>

      <div className="flex flex-wrap gap-2">
        {PERGUNTAS_DO_DIRETOR.map((p) => (
          <Button key={p} variant="outline" size="sm" disabled={ocupado} onClick={() => chat.sendMessage(p)} className="h-auto whitespace-normal text-left">
            {p}
          </Button>
        ))}
        {chat.messages.length > 0 && (
          <Button variant="ghost" size="sm" disabled={ocupado} onClick={chat.reset}>
            Nova conversa
          </Button>
        )}
      </div>

      <Card className="flex flex-col h-[85vh]">
        <CardHeader className="pb-2">
          <CardTitle className="text-base text-primary">NovaRota · Diretoria</CardTitle>
        </CardHeader>
        <CardContent className="flex-1 min-h-0 flex flex-col gap-3">
          <ConversaGenie chat={chat} className="flex-1 min-h-0" />
          {chat.error && <p className="text-sm text-destructive">{chat.error}</p>}
          <GenieChatInput onSend={chat.sendMessage} disabled={ocupado} placeholder="Ex.: qual unidade piorou nas últimas 4 semanas?" />
        </CardContent>
      </Card>
    </div>
  );
}
