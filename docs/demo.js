const get = id => document.getElementById(id)
function decide(allow) {
  get('request').className = allow ? 'allowed' : 'denied'
  get('result').textContent = allow ? 'Allowed once in this demo. Pebble can continue.' : 'Denied in this demo. Pebble will need another approach.'
  get('result').hidden = false
  get('choices').hidden = true
  get('status').textContent = 'Needs you · 0'
  get('reset').focus({preventScroll:true})
}
get('yes').onclick = () => decide(true)
get('no').onclick = () => decide(false)
get('reset').onclick = () => {
  get('request').className = ''
  get('choices').hidden = false
  get('result').hidden = true
  get('status').textContent = 'Needs you · 1'
  document.querySelectorAll('details').forEach(el => { el.open = false })
  get('yes').focus({preventScroll:true})
}
const descriptions = {
  wall:'Session wall with running and completed projects',
  'slim-answer':'A full-size approval question beside the narrow sidebar',
  agents:'An expanded session with four subagents and their latest tools'
}
const buttons = document.querySelectorAll('[data-view]')
for (const button of buttons) {
  button.onclick = () => {
    const view = button.dataset.view
    get('full').href = get('shot').src = 'images/' + view + '.png'
    get('shot').alt = descriptions[view]
    buttons.forEach(b => b.setAttribute('aria-pressed', String(b === button)))
  }
}
