import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/theme.dart';
import '../../widgets/common.dart';

class DocsScreen extends StatelessWidget {
  const DocsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final base = AppConfig.publicApiBase;
    Widget h(String t) => Padding(padding: const EdgeInsets.only(top: 28, bottom: 8), child: Text(t, style: context.text.titleLarge));
    Widget p(String t) => Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(t, style: TextStyle(color: nx.muted, height: 1.6)));
    Widget step(int n, String title, String body, String route, String cta) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SurfaceCard(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$n', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w300, color: nx.faint)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(body, style: TextStyle(color: nx.muted)),
                  TextButton(style: TextButton.styleFrom(padding: EdgeInsets.zero), onPressed: () => context.go(route), child: Text(cta)),
                ]),
              ),
            ]),
          ),
        );

    return SingleChildScrollView(
      child: PageBody(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const PageTitle('Developer Docs', subtitle: 'Call your agents from your own apps, and get help.'),
          h('Quick start'),
          step(1, 'Add a provider key', 'Your agent runs on your provider account.', '/keys', 'Open provider keys'),
          step(2, 'Create and teach an agent', 'Give it instructions, knowledge and a few approved examples.', '/agents/new', 'Create an agent'),
          step(3, 'Create an agent API key', 'Open the agent, go to the API tab and create a key. It’s shown once.', '/agents', 'Open dashboard'),
          h('Endpoint'),
          p('The API is OpenAI-compatible, so any OpenAI SDK works by changing the base URL. The key decides which agent answers; the model field is ignored.'),
          CopyableCode('POST $base/chat/completions\nGET  $base/models', label: 'Routes'),
          const SizedBox(height: 10),
          const CopyableCode('Authorization: Bearer nx_live_…\nContent-Type: application/json', label: 'Headers'),
          const SizedBox(height: 10),
          const CopyableCode('''{
  "messages": [
    { "role": "system", "content": "Optional extra instructions from your app" },
    { "role": "user", "content": "Hello!" }
  ],
  "stream": false,
  "temperature": 0.7,
  "max_tokens": 1024
}''', label: 'Request body'),
          const SizedBox(height: 10),
          const CopyableCode('''{
  "id": "chatcmpl-…",
  "object": "chat.completion",
  "model": "<agent id>",
  "choices": [{ "index": 0, "message": { "role": "assistant", "content": "Hi!" }, "finish_reason": "stop" }]
}''', label: 'Response'),
          p('\nWith "stream": true the response is server-sent events in the OpenAI chunk format, ending with data: [DONE].'),
          h('More endpoints'),
          p('Each key has scopes and limits you set in the agent’s API tab. Calls outside a key’s scopes return 403.'),
          const CopyableCode('''POST /knowledge          {title, content}      scope: knowledge:write
POST /knowledge/upload   multipart file        scope: knowledge:write
POST /resume/grade       multipart file, jobDescription?, githubUsername?   scope: resume:grade''', label: 'Routes'),
          h('rabbit CLI'),
          p('A zero-dependency Node 18+ CLI in the cli/ folder of the Rabbit AI repo. GitHub import uses your existing `gh auth token` (or GITHUB_TOKEN), so private repos work without sharing a token with Rabbit AI.'),
          const CopyableCode('''npm i -g ./cli
rabbit login
rabbit chat
rabbit ask "Summarize our deploy steps"
rabbit knowledge push .
rabbit github import owner/repo
rabbit resume grade cv.pdf --job jd.txt --github octocat''', label: 'Terminal'),
          h('What the agent brings to each request'),
          p('Its instructions, the memories and lessons relevant to the latest user message, matching passages from its knowledge, and up to three approved examples. Your app’s system message is added after the agent’s own instructions. Requests through the API don’t create new memories.'),
          h('Errors'),
          const CopyableCode('''401  Missing, malformed or revoked API key
424  The agent's provider key is missing or turned off
429  Rate limit exceeded (60 requests per minute per key by default)
502  The AI provider rejected the request or is unavailable''', label: 'Status codes'),
          h('Just ask: built-in tools'),
          p('There are no extra buttons for these. Type naturally and the agent picks the tool:'),
          const CopyableCode('''“try again, but shorter”      → regenerates the last answer
“share this chat”             → creates a read-only public link
“stop sharing”                → turns the link off
“what's new in Flutter?”      → searches the web (the agent decides when)
“remember that I use Riverpod” → saved as a standing instruction''', label: 'Examples'),
          h('Help'),
          p('My key is rejected. Open Provider keys and press Test. Most failures are a mistyped key, an expired key or no billing on the provider account.'),
          p('My agent ignores a correction. Check the Learning tab: lessons appear there within a few seconds of a thumbs-down with a note. Make sure "Learn from my feedback" is on, and edit the lesson to be more specific if needed.'),
          p('Can I use local models? Yes, through a Custom endpoint that speaks the OpenAI API over HTTPS, such as vLLM or Ollama behind a tunnel. Private and localhost addresses are blocked for security.'),
          p('Is my data used to train models? Not by Rabbit AI. Providers handle your requests under your agreement with them.'),
          p('Why did web search return little? DuckDuckGo has no official full-results API. Rabbit AI uses its Instant Answer API plus its lite results page, which can rate-limit servers. Answers still work; they just cite fewer sources.'),
          p('What does the free tier include? A daily number of messages on every chat model Groq currently serves, using the server’s Groq key. Add your own Groq key (also free) for your own higher limits.'),
          const SizedBox(height: 48),
        ]),
      ),
    );
  }
}
