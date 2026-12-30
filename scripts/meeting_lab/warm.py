"""Prime only shared instructions, never a transcript, expected answer or customer memory."""
import os
import requests
from syntrace_ai.meetings.prompts import LOCAL_SESSION_PROMPT

payload = dict(model=os.environ["OLLAMA_CHAT_MODEL"], stream=False, format="json",
               messages=[dict(role="user", content=LOCAL_SESSION_PROMPT.split("At most {limit}")[0]
                              .replace("{{", "{").replace("}}", "}"))],
               options=dict(temperature=0, num_predict=1, num_ctx=8192))
requests.post(os.environ["OLLAMA_URL"] + "/api/chat", json=payload, timeout=100).raise_for_status()
