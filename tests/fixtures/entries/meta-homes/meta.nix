{ homes, ... }: if homes == [ ] then { tier = "bare"; } else { tier = "homed"; }
