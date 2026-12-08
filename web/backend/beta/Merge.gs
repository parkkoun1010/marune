/* A second script file of the beta project, run by hand from the Apps Script editor after the measurement period.
 * No route or request parameter reaches it. Apps Script files share one global scope, so this file uses Code.gs's
 * TABS, openTab, bookIds, exactHeaders, cell, has, and hashId, and declares no name Code.gs declares.
 *
 * writeMergeGroups() writes the public workbook's merges tab: one row per browser whose application email, trimmed
 * and lower-cased, another browser also used, with the browser id hashed as on the public events rows. The analysis
 * (tools/analyze-xyz.mjs) merges those browsers from the public workbook alone. No email is written, only the merges
 * tab changes, and a re-run replaces its rows. Groups are numbered in the order of their first application.
 */

var MERGES_HEADERS = ['group_id', 'browser_id'];

function writeMergeGroups() {
  var priv = openTab('beta_applications');
  openTab('events'); // the public workbook is set up and holds no private tab
  var book = SpreadsheetApp.openById(bookIds().EVENTS_SHEET_ID);
  var headers = TABS.beta_applications.headers;
  var last = priv.getLastRow();
  var rows = last < 2 ? [] : priv.getRange(2, 1, last - 1, headers.length).getValues();
  var browsersOf = Object.create(null); // email -> its distinct raw browser ids, in row order
  var emails = [];
  for (var i = 0; i < rows.length; i++) {
    var email = String(rows[i][headers.indexOf('email')]).trim().toLowerCase();
    var browser = String(rows[i][headers.indexOf('browser_id')]);
    if (!browsersOf[email]) {
      browsersOf[email] = [];
      emails.push(email);
    }
    if (!has(browsersOf[email], browser)) browsersOf[email].push(browser);
  }
  var values = [MERGES_HEADERS];
  var groups = 0;
  for (var j = 0; j < emails.length; j++) {
    var browsers = browsersOf[emails[j]];
    if (browsers.length < 2) continue;
    groups++;
    for (var b = 0; b < browsers.length; b++) values.push([cell(groups), cell(hashId(browsers[b]))]);
  }
  var sheet = book.getSheetByName('merges') || book.insertSheet('merges');
  if (sheet.getLastRow() > 0 && !exactHeaders(sheet, MERGES_HEADERS)) throw new Error('merges: the tab has content and its header row differs');
  sheet.clearContents();
  var range = sheet.getRange(1, 1, values.length, MERGES_HEADERS.length);
  range.setNumberFormat('@');
  range.setValues(values);
  SpreadsheetApp.flush();
  var counts = { applications: rows.length, groups: groups, browsers: values.length - 1 };
  console.log('writeMergeGroups ' + JSON.stringify(counts));
  return counts;
}
