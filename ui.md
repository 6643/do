```do
use_tap(ctx: Context) -> RefSpec {
    handler on_tap(ctx: Context, event: Event) {
        add(ctx, "count", 1)
    }

    handler init(ctx: Context, el: Element) -> ListenerId {
        return addEventListener(el, "pointerup", on_tap, ctx)
    }

    handler drop(ctx: Context, el: Element, listener: ListenerId) {
        removeEventListener(listener)
    }

    return RefSpec {
        context: ctx,
        init: init,
        drop: drop,
    }
}

demo(ctx: Context) -> VNode {
    set(ctx, "count", ref<u32>(0))
    set(ctx, "vis", ref<bool>(true))

    handler add_count(ctx: Context, value: u32) {
        print(get(ctx, .count), value)
    }
    handler set_vis(ctx: Context, value: bool) {
        print("visible", value)
    }

    handler children(ctx: Context) -> List<VNode> {
        return [
            if get(ctx, "vis") text("I am here"),
            text(get(user, .books, 1, name)),
            button(ref: use_tap(ctx), children: text("+1")),
        ]
    }

    return div(
        watch: [
            bind(ctx, "count", add_count),
            bind(ctx, "vis", set_vis),
        ],
        children: builder(ctx, children),
    )
}


////////////////////////////////////////////////////

struct Abc {
    count: Ref<u32>
    vis: Ref<bool>
    user: User
}

on_tap(state: Abc, event: Event) {
    add(state, .count, 1)
}

init(state: Abc, el: Element) -> ListenerId {
    return addEventListener(el, "pointerup", on_tap, state)
}

drop(state: Abc, el: Element, listener: ListenerId) {
    removeEventListener(listener)
}

use_tap(state: Abc) -> RefSpec {
    return RefSpec {
        state: state,
        init: init,
        drop: drop,
    }
}

add_count(state: Abc, value: u32) {
    print(get(state, .count), value)
}

set_vis(state: Abc, value: bool) {
    print("visible", value)
}

builder(state: Abc) -> List<VNode> {
    return [
        if get(state, .vis) text("I am here"),
        text(get(state.user.books[1].name)),
        button(ref: use_tap(state), children: text("+1")),
    ]
}

demo(state: Abc) -> VNode {
    return div(
        watch: [
            bind(state, .count, add_count),
            bind(state, .vis, set_vis),
        ],
        children: builder(state),
    )
}




////////////


fn use_tap(state: Abc) -> RefSpec {

    // ...这里要执行一段代码。


    return (el Element) {
        lid = addEventListener(el, "pointerup", on_tap, state)
        return () {
            removeEventListener(lid)
        }
    }
}



demo(state: Abc) -> VNode {
    return div(
        watch: [
            bind(state, .count, add_count),
            bind(state, .vis, set_vis),
        ],
        children: builder(state),
    )
}



use_tap() {
    return (state, el) -> (lid) {
        lid = addEventListener(el, "pointerup", on_tap_dispatch)
        return (lid) {
            removeEventListener(lid)
        }
    }
}



<div ref={use_tap()}>

```
