import Foundation

let defaultStyle = """
    .captions {
      position: absolute;
      inset: 6% 7% 10%;
      display: flex;
      flex-direction: column;
      justify-content: end;
      align-items: center;
      gap: 1.5vmin;
      font: 750 5.8vmin/1.22 system-ui;
      text-align: center;
      color: white;
    }
    .caption {
      background: rgb(10 12 22 / 78%);
      padding: .18em .45em;
      border-radius: .28em;
    }
    .word { display: inline-block; transition: color 80ms linear; }
    .active { color: #ffe156; animation: pop 150ms ease-out; }
    @keyframes pop { from { transform: scale(1.13); } to { transform: scale(1); } }
    """

// Replay state boundaries from the start of each visible phrase. A seek and a
// sequential render then give CSS transitions the same history.
func page(groups: [Group], style: String) throws -> String {
    let payload = try json(groups).base64EncodedString()
    let path = style.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    return #"""
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'self' 'unsafe-inline' file:; font-src file: data:; img-src file: data:; script-src 'unsafe-inline'">
        <style>html,body{margin:0;overflow:hidden;background:transparent}</style>
        <link rel="stylesheet" href="\#(path)">
        <main class="captions"></main>
        <script>
        const groups=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('\#(payload)'),c=>c.charCodeAt(0))));
        const root=document.querySelector('main');
        const origins=new WeakMap();
        function seek(target,time) {
          for (const animation of target.getAnimations({subtree:true})) {
            if(!origins.has(animation)) {
              origins.set(animation,time);
              animation.pause();
            }
            animation.currentTime=(time-origins.get(animation))*1000;
          }
        }
        function drawFrame(t) {
          if(!document.querySelector('link').sheet) throw Error('Stylesheet failed to load');
          root.replaceChildren();
          seek(root,0);
          for(const g of groups) {
            if(t<g.start || t>=g.end) continue;
            const box=document.createElement('div');
            box.className='caption';
            box.dataset.source=g.source;
            box.dataset.clip=g.clip;
            box.style.setProperty('--caption-duration',(g.end-g.start)+'s');
            box.style.setProperty('--word-count',g.words.length);
            const spans=g.words.map((w,i)=>{
              const span=document.createElement('span');
              span.textContent=w.text;
              span.className='word upcoming';
              span.style.setProperty('--word-index',i);
              span.style.setProperty('--word-start',w.start+'s');
              span.style.setProperty('--word-duration',(w.end-w.start)+'s');
              if(i) box.append(' ');
              box.append(span);
              return span;
            });
            root.append(box);
            seek(box,g.start);
            const events=new Set(g.words.flatMap(w=>[w.start,w.end]));
            for(const at of [...events].sort((a,b)=>a-b)) {
              if(at>t) break;
              seek(box,at);
              spans.forEach((span,i)=>{
                const w=g.words[i];
                span.className='word '+(at<w.start?'upcoming':at<w.end?'active':'spoken');
              });
              seek(box,at);
            }
          }
          seek(root,t);
        }
        </script>
        """#
}
