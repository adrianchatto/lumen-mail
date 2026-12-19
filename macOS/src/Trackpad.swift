import AppKit

// Lock the axis once. Never arm a second row on scroll inertia.
struct Trackpad {
    var start:CGPoint?
    var sum=CGPoint.zero
    var horizontal=false
    var blocked=false
    mutating func handle(_ phase:NSEvent.Phase, _ point:CGPoint, _ delta:CGPoint, _ emit:(String,CGFloat,CGFloat)->Void){
        if phase.contains(.began) || phase.contains(.mayBegin) {
            if horizontal {emit("cancel",0,0)}
            self=Trackpad()
            start=point
        }
        if phase.contains(.cancelled) {
            if horizontal {emit("cancel",0,0)}
            self=Trackpad()
            return
        }
        guard let origin=start else {return}
        if !blocked && !horizontal {
            sum.x+=delta.x;sum.y+=delta.y
            if max(abs(sum.x),abs(sum.y))>=8 {
                if abs(sum.x)>1.5*abs(sum.y) {
                    horizontal=true
                    emit("begin",origin.x,origin.y)
                    emit("move",sum.x,sum.y)
                } else {blocked=true}
            }
        } else if horizontal && delta != .zero {emit("move",delta.x,delta.y)}
        if phase.contains(.ended) {
            if horizontal {emit("end",0,0)}
            self=Trackpad()
        }
    }
}
