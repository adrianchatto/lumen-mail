import Foundation
import EventKit
import AppKit

/// Small bridge for the optional Reminders and Notes panes.
final class AppleServices {
    private let store = EKEventStore()
    private func str(_ p:[String:Any],_ k:String)->String { p[k] as? String ?? "" }
    private func result(_ reply:@escaping (Any?,String?)->Void,_ value:Any?=nil,_ error:String?=nil) { DispatchQueue.main.async { reply(value,error) } }
    func handle(_ p:[String:Any], reply:@escaping (Any?,String?)->Void) {
        guard p["action"] as? String == "organizer" else { result(reply,nil,"Unknown action."); return }
        let op = str(p,"op")
        if op.hasPrefix("task.") { handleTask(op,p,reply); return }
        if op.hasPrefix("note.") { handleNote(op,p,reply); return }
        result(reply,nil,"Unknown organizer operation.")
    }
    private func taskAuth(_ done:@escaping (Bool)->Void) {
        if #available(macOS 14.0, *) {
            switch EKEventStore.authorizationStatus(for:.reminder) {
            case .fullAccess: done(true)
            case .denied, .restricted: done(false)
            default: store.requestFullAccessToReminders(completion: { ok,_ in done(ok) })
            }
        } else {
            let s=EKEventStore.authorizationStatus(for:.reminder)
            if s == .authorized { done(true) }
            else if s == .denied || s == .restricted { done(false) }
            else { store.requestAccess(to:.reminder) { ok,_ in done(ok) } }
        }
    }
    private func handleTask(_ op:String,_ p:[String:Any],_ reply:@escaping (Any?,String?)->Void) {
        taskAuth { [weak self] allowed in
            guard let self=self else { return }
            guard allowed else { self.result(reply,nil,"Reminders access is unavailable or denied. You can enable it in System Settings → Privacy & Security → Reminders."); return }
            let lists=self.store.calendars(for:.reminder)
            if op == "task.lists" { self.result(reply,lists.map { ["id":$0.calendarIdentifier,"title":$0.title] }); return }
            if op == "task.list" {
                let id=self.str(p,"listId"); guard let list=lists.first(where:{$0.calendarIdentifier==id}) ?? lists.first else { self.result(reply,[]); return }
                let pred=self.store.predicateForReminders(in: [list]); self.store.fetchReminders(matching:pred) { rows in
                    let items=(rows ?? []).map { r -> [String:Any] in ["id":r.calendarItemIdentifier,"title":r.title ?? "","completed":r.isCompleted,"due":r.dueDateComponents.flatMap{Calendar.current.date(from:$0)}.map{ISO8601DateFormatter().string(from:$0)} ?? ""] }
                    self.result(reply,["listId":list.calendarIdentifier,"items":items])
                }; return
            }
            guard let list=lists.first(where:{$0.calendarIdentifier==self.str(p,"listId")}),list.allowsContentModifications else {
                self.result(reply,nil,"Choose a writable Reminders list.");return
            }
            let reminder:EKReminder
            if op == "task.create" {
                reminder=EKReminder(eventStore:self.store);reminder.calendar=list
                if !self.str(p,"context").isEmpty {reminder.notes=self.str(p,"context")}
            } else {
                guard let found=self.store.calendarItem(withIdentifier:self.str(p,"id")) as? EKReminder,
                      found.calendar.calendarIdentifier==list.calendarIdentifier else {
                    self.result(reply,nil,"Reminder moved or no longer available. Refresh the list.");return
                }
                reminder=found
            }
            if op == "task.create" || op == "task.update" {
                let title=self.str(p,"title").trimmingCharacters(in:.whitespacesAndNewlines)
                guard !title.isEmpty else { self.result(reply,nil,"Enter a reminder title.");return }
                if let due=p["due"] as? String {
                    if due.isEmpty {
                        reminder.dueDateComponents=nil
                        reminder.alarms=reminder.alarms?.filter{$0.structuredLocation != nil}
                    } else {
                        guard let date=ISO8601DateFormatter().date(from:due) else {self.result(reply,nil,"Invalid due date.");return}
                        let parts=Calendar.current.dateComponents([.calendar,.timeZone,.year,.month,.day,.hour,.minute],from:date)
                        reminder.dueDateComponents=parts
                        if reminder.startDateComponents==nil {reminder.startDateComponents=parts}
                        let extra=reminder.alarms?.filter{$0.structuredLocation != nil} ?? []
                        reminder.alarms=extra+[EKAlarm(absoluteDate:date)]
                    }
                }
                reminder.title=title
            } else if op == "task.complete" { reminder.isCompleted=p["completed"] as? Bool ?? true }
            else { self.result(reply,nil,"Unknown reminder operation."); return }
            do { try self.store.save(reminder,commit:true); self.result(reply,["ok":true]) } catch { self.result(reply,nil,error.localizedDescription) }
        }
    }
    private func handleNote(_ op:String,_ p:[String:Any],_ reply:@escaping (Any?,String?)->Void) {
        if op == "note.open" { NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Notes.app")); result(reply,["ok":true]); return }
        do {
            let args:[String]
            switch op {
            case "note.folders": args=[op]
            case "note.list": args=[op,str(p,"folderId")]
            case "note.read": args=[op,str(p,"id")]
            case "note.create": args=[op,str(p,"folderId"),str(p,"title"),Self.htmlEscape(str(p,"body"))]
            case "note.update": args=[op,str(p,"id"),str(p,"title"),Self.htmlEscape(str(p,"append")),str(p,"originalTitle")]
            default: result(reply,nil,"Unknown Notes operation.");return
            }
            let response=try Self.invokeNotes(args)
            if op=="note.folders" || op=="note.list" {
                let ids=response.atIndex(1),titles=response.atIndex(2)
                let count=min(ids?.numberOfItems ?? 0,titles?.numberOfItems ?? 0)
                let rows=(0..<count).map { i in
                    ["id":ids?.atIndex(i+1)?.stringValue ?? "", "title":titles?.atIndex(i+1)?.stringValue ?? ""]
                }
                if op=="note.folders" {result(reply,rows)}
                else {result(reply,["items":rows])}
            } else if op=="note.read" {
                result(reply,["body":response.stringValue ?? ""])
            } else {result(reply,["ok":true])}
        } catch {result(reply,nil,error.localizedDescription)}
    }
    private static func htmlEscape(_ value:String)->String {
        value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
            .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
            .replacingOccurrences(of:"\n",with:"<br>")
    }
    // User data travels as typed AppleEvent arguments and is never interpolated into a script.
    private static let source = #"""
on lumenrequest(argv)
 set operationName to item 1 of argv
 if operationName is "probe" then return item 2 of argv
 tell application "Notes"
  if operationName is "note.folders" then
   return {id of every folder, name of every folder}
  end if
  set requestedID to item 2 of argv
  if operationName is "note.list" or operationName is "note.create" then
   set f to first folder whose id is requestedID
   if operationName is "note.list" then
    return {id of every note of f, name of every note of f}
   end if
   set newTitle to item 3 of argv
   set newBody to item 4 of argv
   set n to make new note at f with properties {name:newTitle, body:newBody}
   return id of n
  end if
  set n to first note whose id is requestedID
  if password protected of n then error "Open protected notes in Apple Notes."
  if operationName is "note.read" then return plaintext of n
  if operationName is "note.update" then
   set newTitle to item 3 of argv
   set extraText to item 4 of argv
   if (name of n) is not (item 5 of argv) then error "This note has changed. Refresh before editing it."
   if extraText is not "" then
    set existingBody to body of n
    if (count of attachments of n) > 0 or existingBody contains "<img" or existingBody contains "<object" or existingBody contains "<table" or existingBody contains "<input" then error "Open this rich note in Apple Notes to preserve its contents."
    set body of n to existingBody & "<div><br></div><div>" & extraText & "</div>"
   end if
   if newTitle is not "" and newTitle is not (item 5 of argv) then set name of n to newTitle
   return "ok"
  end if
 end tell
end lumenrequest
"""#
    static func invokeNotes(_ args:[String]) throws -> NSAppleEventDescriptor {
        guard let script=NSAppleScript(source:source) else {throw Failure("Notes automation is unavailable.")}
        var error:NSDictionary?
        guard script.compileAndReturnError(&error) else {throw Failure((error?[NSAppleScript.errorMessage] as? String) ?? "Could not prepare Notes.")}
        // 'ascr' / 'psbr' with subroutine name 'snam'.
        let event=NSAppleEventDescriptor(eventClass:AEEventClass(0x61736372),eventID:AEEventID(0x70736272),targetDescriptor:nil,returnID:AEReturnID(kAutoGenerateReturnID),transactionID:AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string:"lumenrequest"),forKeyword:AEKeyword(0x736e616d))
        let values=NSAppleEventDescriptor.list(),parameters=NSAppleEventDescriptor.list()
        for (i,arg) in args.enumerated(){values.insert(NSAppleEventDescriptor(string:arg),at:i+1)}
        parameters.insert(values,at:1)
        event.setParam(parameters,forKeyword:keyDirectObject)
        let result=script.executeAppleEvent(event,error:&error)
        if let error=error {
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 {throw Failure("Allow Buddha Mail to use Notes in System Settings → Privacy & Security → Automation.")}
            throw Failure((error[NSAppleScript.errorMessage] as? String) ?? "Could not reach Apple Notes.")
        }
        return result
    }
}
