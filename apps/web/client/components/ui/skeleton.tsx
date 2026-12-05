import { useRender } from "@base-ui/react/use-render"
import { cn } from "@/lib/utils"

function Skeleton({ className, render, ...props }: useRender.ComponentProps<"div">) {
  return useRender({
    defaultTagName: "div",
    render,
    props: { "data-slot": "skeleton", className: cn("animate-pulse rounded-md bg-muted", className), ...props },
  })
}

export { Skeleton }
