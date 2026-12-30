' The half that program.bas includes.
type box
  wide, tall
  label$ = "a box"
end type

function area(wide, tall = 1)
  answer = wide * tall
  return answer
end function

function share(count)
  return count / (count - 3)
end function
