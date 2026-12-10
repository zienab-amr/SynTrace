import React from 'react';

function safeHref(value) {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.username && !url.password ? url.href : null;
  } catch {
    return null;
  }
}

// path/to/file.ext:12 or path/to/file.ext:12-20 (code line reference returned by the assistant)
const CODE_REF = /^([\w@./\\-]+\.[A-Za-z0-9]{1,8}):(\d{1,6})(?:-(\d{1,6}))?$/;

function InlineContent({ text }) {
  const pattern = /(\[[^\]]+\]\(https:\/\/[^\s)]+\)|`[^`]+`|\*\*[^*]+\*\*|~~[^~]+~~|(?<!\*)\*[^*\n]+\*(?!\*))/g;
  const chunks = String(text ?? '').split(pattern).filter(Boolean);
  return chunks.map((chunk, index) => {
    const link = chunk.match(/^\[([^\]]+)\]\((https:\/\/[^\s)]+)\)$/);
    if (link) {
      const href = safeHref(link[2]);
      return href ? <a key={index} href={href} target="_blank" rel="noopener noreferrer nofollow">{link[1]}</a> : <React.Fragment key={index}>{chunk}</React.Fragment>;
    }
    if (chunk.startsWith('`') && chunk.endsWith('`')) {
      const inner = chunk.slice(1, -1);
      const ref = inner.match(CODE_REF);
      if (ref) {
        const range = ref[3] ? `lines ${ref[2]}–${ref[3]}` : `line ${ref[2]}`;
        return <code key={index} dir="ltr" className="st-chat-coderef" title={`${ref[1]} · ${range}`}>{inner}</code>;
      }
      return <code key={index} dir="ltr">{inner}</code>;
    }
    if (chunk.startsWith('**') && chunk.endsWith('**')) return <strong key={index}>{chunk.slice(2, -2)}</strong>;
    if (chunk.startsWith('~~') && chunk.endsWith('~~')) return <del key={index}>{chunk.slice(2, -2)}</del>;
    if (chunk.startsWith('*') && chunk.endsWith('*')) return <em key={index}>{chunk.slice(1, -1)}</em>;
    return <React.Fragment key={index}>{chunk}</React.Fragment>;
  });
}

function isRule(line) { return /^\s*(?:---+|___+|\*\*\*+)\s*$/.test(line); }
function isList(line) { return /^\s*(?:[-*+]\s+|\d+[.)]\s+)/.test(line); }
function isHeading(line) { return /^\s{0,3}#{1,6}\s+/.test(line); }
function isBlockStart(lines, index) {
  const line = lines[index] || '';
  return !line.trim() || /^\s*```/.test(line) || isHeading(line) || isRule(line) || /^\s*>/.test(line) || isList(line) || (line.includes('|') && lines[index + 1]?.match(/^\s*\|?\s*:?-{3,}/));
}

function TableBlock({ rows }) {
  const cells = (row) => row.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map((cell) => cell.trim());
  const headings = cells(rows[0]);
  const body = rows.slice(2).filter((row) => row.trim());
  return (
    <div className="st-chat-markdown-table-wrap">
      <table className="st-chat-markdown-table" dir="auto">
        <thead><tr>{headings.map((cell, index) => <th key={index}><InlineContent text={cell}/></th>)}</tr></thead>
        <tbody>{body.map((row, rowIndex) => <tr key={rowIndex}>{cells(row).map((cell, index) => <td key={index}><InlineContent text={cell}/></td>)}</tr>)}</tbody>
      </table>
    </div>
  );
}

export default function MessageContent({ content = '' }) {
  const lines = String(content).replace(/\r\n?/g, '\n').split('\n');
  const blocks = [];
  let index = 0;

  while (index < lines.length) {
    const line = lines[index];
    if (!line.trim()) { index += 1; continue; }

    if (/^\s*```/.test(line)) {
      const language = line.trim().slice(3).trim();
      index += 1;
      const code = [];
      while (index < lines.length && !/^\s*```/.test(lines[index])) code.push(lines[index++]);
      if (index < lines.length) index += 1;
      blocks.push(<pre className="st-chat-markdown-code" dir="ltr" key={`code-${blocks.length}`}><code data-language={language || undefined}>{code.join('\n')}</code></pre>);
      continue;
    }

    if (line.includes('|') && lines[index + 1]?.match(/^\s*\|?\s*:?-{3,}/)) {
      const rows = [line, lines[index + 1]];
      index += 2;
      while (index < lines.length && lines[index].includes('|') && lines[index].trim()) rows.push(lines[index++]);
      blocks.push(<TableBlock rows={rows} key={`table-${blocks.length}`}/>);
      continue;
    }

    if (isHeading(line)) {
      const match = line.match(/^\s{0,3}(#{1,6})\s+(.*)$/);
      const Tag = `h${Math.min(match[1].length, 4)}`;
      blocks.push(<Tag className="st-chat-markdown-heading" dir="auto" key={`heading-${blocks.length}`}><InlineContent text={match[2]}/></Tag>);
      index += 1;
      continue;
    }

    if (isRule(line)) { blocks.push(<hr key={`rule-${blocks.length}`}/>); index += 1; continue; }

    if (/^\s*>/.test(line)) {
      const quote = [];
      while (index < lines.length && /^\s*>/.test(lines[index])) quote.push(lines[index++].replace(/^\s*>\s?/, ''));
      blocks.push(<blockquote dir="auto" key={`quote-${blocks.length}`}><MessageContent content={quote.join('\n')}/></blockquote>);
      continue;
    }

    if (isList(line)) {
      const ordered = /^\s*\d+[.)]\s+/.test(line);
      const Tag = ordered ? 'ol' : 'ul';
      const items = [];
      while (index < lines.length && isList(lines[index]) && /^\s*\d+[.)]\s+/.test(lines[index]) === ordered) {
        items.push(lines[index++].replace(/^\s*(?:[-*+]\s+|\d+[.)]\s+)/, ''));
      }
      blocks.push(<Tag className="st-chat-markdown-list" dir="auto" key={`list-${blocks.length}`}>{items.map((item, itemIndex) => <li key={itemIndex}><InlineContent text={item}/></li>)}</Tag>);
      continue;
    }

    const paragraph = [line.trim()];
    index += 1;
    while (index < lines.length && !isBlockStart(lines, index)) paragraph.push(lines[index++].trim());
    blocks.push(<p className="st-chat-markdown-paragraph" dir="auto" key={`paragraph-${blocks.length}`}><InlineContent text={paragraph.join(' ')}/></p>);
  }

  return <div className="st-chat-markdown">{blocks}</div>;
}
