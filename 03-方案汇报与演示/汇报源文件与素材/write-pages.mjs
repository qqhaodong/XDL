import fs from 'node:fs';

export default async ({ slidep, fs }) => {
  const list = JSON.parse(fs.readFileSync('batch-list.json', 'utf8'));
  const noVisual = new Set(['02', '03', '08', '17', '23', '26', '27']);
  const deck = await slidep.open('X媒体浏览器与下载器-方案汇报.pptx');
  for (const name of list) {
    const num = name.replace('.slide', '');
    const useVisual = !noVisual.has(num);
    const res = await deck.page.append({
      dslFile: 'slides/' + name,
      ...(useVisual ? { visual: true } : {}),
    });
    const receipt = { source: name, pageIndex: res.pageIndex, slideCount: res.slideCount, visual: useVisual, ok: res.ok };
    fs.appendFileSync('write-progress.jsonl', JSON.stringify(receipt) + '\n');
    console.log(JSON.stringify(receipt));
  }
  return { written: list.length };
};
