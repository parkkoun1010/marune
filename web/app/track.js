// Anonymous usage events of the web app go through here only. track(name) sends the event's name with this visit's
// browser id and flags (js/funnel.js), never what the user typed or planned: no titles, times, or categories.
// Names: app_open, app_week_saved, app_event_added, app_replan_applied, app_record_saved, app_backup_exported.

export { track } from '../js/funnel.js';
