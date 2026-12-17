import { useCallback, useEffect, useRef, useState } from 'react';
import { sessionScope } from '../../lib/sessionScope.js';

// Explicit opt-in, device-local voices only. No protected chat text is sent to a speech API.
export function useJarvisVoice(lastAssistant, sending, activeId) {
  const [enabled,setEnabled]=useState(false);
  const [speaking,setSpeaking]=useState(false);
  const [notice,setNotice]=useState('');
  const utterance=useRef(null);
  const wasSending=useRef(false);
  const previousId=useRef(activeId);
  const stop=useCallback(()=>{if(utterance.current){utterance.current=null;window.speechSynthesis?.cancel()}setSpeaking(false)},[]);
  const speak=useCallback((text)=>{
    if(!text||!window.speechSynthesis||typeof window.SpeechSynthesisUtterance!=='function'){setNotice('Device speech is unavailable.');return false}
    const lang=/[\u0600-\u06ff]/.test(text)?'ar':'en';
    const voice=window.speechSynthesis.getVoices().find(v=>v.localService&&v.lang.toLowerCase().startsWith(lang));
    if(!voice){setNotice(`No device-local ${lang==='ar'?'Arabic':'English'} voice is available. Install one in your system speech settings.`);return false}
    stop();setNotice('');
    const next=new SpeechSynthesisUtterance(String(text).replace(/```[\s\S]*?```/g,' Code block. ').replace(/[*#`]/g,'').slice(0,5000));next.voice=voice;next.lang=voice.lang;next.rate=.95;
    utterance.current=next;
    next.onstart=()=>{if(utterance.current===next)setSpeaking(true)};
    next.onend=()=>{if(utterance.current===next){utterance.current=null;setSpeaking(false)}};
    next.onerror=()=>{if(utterance.current===next){utterance.current=null;setSpeaking(false);setNotice('Voice playback could not start. Try again.')}};
    try{window.speechSynthesis.speak(next);return true}catch{utterance.current=null;setNotice('Voice playback could not start.');return false}
  },[stop]);
  const toggle=useCallback(name=>{if(enabled){setEnabled(false);stop();setNotice('');return}if(speak(`Good to see you${name?', '+name:''}. I'm Jarvis, your AI companion. Ready to make something brilliant today?`))setEnabled(true)},[enabled,speak,stop]);
  useEffect(()=>{const previous=wasSending.current;wasSending.current=sending;
    if(previousId.current!==activeId){previousId.current=activeId;if(!previous&&!sending)stop()}
    if(sending&&!previous)stop();
    if(enabled&&previous&&!sending&&lastAssistant?.kind==='backend'&&!lastAssistant.restricted&&lastAssistant.text)speak(lastAssistant.text);
  },[enabled,sending,lastAssistant?.id,lastAssistant?.kind,lastAssistant?.text,activeId,speak,stop]);
  useEffect(()=>sessionScope.registerCache(()=>{stop();setEnabled(false);setNotice('');wasSending.current=false}),[stop]);
  useEffect(()=>()=>{if(utterance.current){utterance.current=null;window.speechSynthesis?.cancel()}},[]);
  return {enabled,speaking,notice,toggle,stop};
}
