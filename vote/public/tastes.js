export const categories = { 1:'Film', 2:'Cars', 10:'Music', 15:'Animals', 17:'Sports', 19:'Travel', 20:'Gaming', 23:'Comedy', 24:'Entertainment', 26:'How-to', 27:'Education', 28:'Science & tech' };

export async function summarize(token, send = fetch) {
  async function read(route) {
    const response = await send('https://www.googleapis.com/youtube/v3/' + route,
      { headers: { Authorization: 'Bearer ' + token }, cache: 'no-store', redirect: 'error' });
    if (!response.ok) throw new Error('YouTube unavailable');
    return (await response.json()).items || [];
  }
  const [videos, subscriptions] = await Promise.all([
    read('videos?part=snippet&myRating=like&maxResults=50&fields=items(snippet(channelId,categoryId))'),
    read('subscriptions?part=snippet&mine=true&maxResults=50&fields=items(snippet(resourceId/channelId))')
  ]);
  const likes = {}, topics = {};
  for (const { snippet } of videos) {
    if (snippet?.channelId) likes[snippet.channelId] = (likes[snippet.channelId] || 0) + 1;
    if (categories[snippet?.categoryId]) topics[snippet.categoryId] = (topics[snippet.categoryId] || 0) + 1;
  }
  const top = (map, n) => Object.fromEntries(Object.entries(map).sort((a,b) => b[1]-a[1]).slice(0,n));
  const channels = subscriptions.map(s => s.snippet?.resourceId?.channelId).filter(Boolean).slice(0,12);
  if (!channels.length && !Object.keys(likes).length) throw new Error('Empty profile');
  return { channels, likes: top(likes,12), topics: top(topics,6) };
}

// Only the phone that created this invitation has the private key.
export async function seal(host, code, profile) {
  const curve = { name:'ECDH', namedCurve:'P-256' };
  const remote = await crypto.subtle.importKey('raw', Uint8Array.from(atob(host), c => c.charCodeAt(0)), curve, false, []);
  const pair = await crypto.subtle.generateKey(curve, true, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name:'ECDH', public:remote }, pair.privateKey, 256);
  const key = await crypto.subtle.importKey('raw', await crypto.subtle.digest('SHA-256',bits), 'AES-GCM', false, ['encrypt']);
  const iv = crypto.getRandomValues(new Uint8Array(12)), encoder = new TextEncoder();
  const data = await crypto.subtle.encrypt({ name:'AES-GCM', iv, additionalData:encoder.encode(code) }, key, encoder.encode(JSON.stringify(profile)));
  const pub = await crypto.subtle.exportKey('raw',pair.publicKey);
  return btoa(String.fromCharCode(...new Uint8Array(pub), ...iv, ...new Uint8Array(data)));
}
