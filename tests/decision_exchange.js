// Feed the real desktop review model synthetic inbox rows. No WebView or account needed.
const fs = require('node:fs');
const gate = require('../macOS/ui/domains.js');
const {account, previous, seed, action, domain, records} = JSON.parse(fs.readFileSync(0, 'utf8'));
const message = {fromAddr:'sender@' + domain, box:'Inbox', read:true, uid:55, valid:'42'};
const state = previous || {user:account, rows:[message], domainReview:{decisions:seed, known:{}, seeded:true, seededInbox:true}};
if (action && !gate.decide(state, domain, action)) throw Error('Invalid test decision');
gate.merge(state, records);
process.stdout.write(JSON.stringify({state, records:gate.records(state), status:gate.status(state, message)}));
