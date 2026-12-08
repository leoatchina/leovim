vim9script
# vim9debug: settings.
#
# Ports the option surface of the original vimspector settings (ui_mode,
# sidebar_width, topbar_height, bottombar_height, code_minwidth,
# code_minheight, terminal_minwidth, terminal_minheight, enable_winbar,
# enable_auto_hover, sign_priority, mappings) to plain Vim9 script.
#
# Every option is read from g:vim9debug_<name> and falls back to DEFAULTS.

const DEFAULTS: dict<any> = {
  ui_mode: 'auto',
  bottombar_height: 10,
  disassembly_height: 20,
  variables_display_mode: 'compact',

  # ui_mode == 'horizontal'
  sidebar_width: 50,
  code_minwidth: 82,
  terminal_maxwidth: 80,
  terminal_minwidth: 10,

  # ui_mode == 'vertical'
  topbar_height: 15,
  code_minheight: 20,
  terminal_maxheight: 15,
  terminal_minheight: 5,

  enable_winbar: true,
  enable_auto_hover: true,

  session_file_name: '.vim9debug.session',
  toggle_disables_breakpoint: false,

  sign_priority: {
    vim9debugPC: 200,
    vim9debugPCBP: 200,
    vim9debugNonActivePC: 9,
    vim9debugBP: 9,
    vim9debugBPCond: 9,
    vim9debugBPLog: 9,
    vim9debugBPDisabled: 9,
    vim9debugCurrentThread: 200,
    vim9debugCurrentFrame: 200,
  },

  mappings: {
    variables: {
      expand_collapse: ['<CR>', '<2-LeftMouse>'],
      delete: ['<Del>'],
      set_value: ['<C-CR>', '<leader><CR>'],
      read_memory: ['<leader>m'],
    },
    stack_trace: {
      expand_or_jump: ['<CR>', '<2-LeftMouse>'],
      focus_thread: ['<leader><CR>'],
    },
    breakpoints: {
      toggle: ['t', '<F9>'],
      toggle_all: ['T'],
      delete: ['dd', '<Del>'],
      edit: ['cc', 'C'],
      add_line: ['i', 'a', 'o', '<Insert>'],
      add_func: ['I', 'A', 'O', '<leader><Insert>'],
      jump_to: ['<2-LeftMouse>', '<Enter>'],
    },
  },
}

# The name of the vim variable that stores an option.
def VarName(name: string): string
  return 'vim9debug_' .. name
enddef

legacy def vim9debug#settings#Defaults(): dict<any>
  return deepcopy(DEFAULTS)
enddef

legacy def vim9debug#settings#Has(name: string): bool
  return has_key(DEFAULTS, name)
enddef

legacy def vim9debug#settings#Get(name: string, default: any = null): any
  var value: any = get(g:, VarName(name), null)
  if type(value) != v:t_none
    return value
  endif
  if type(default) != v:t_none
    return default
  endif
  return get(DEFAULTS, name, null)
enddef

legacy def vim9debug#settings#Int(name: string, default: number = 0): number
  var value: any = get(g:, VarName(name), null)
  if type(value) == v:t_none
    value = get(DEFAULTS, name, default)
  endif
  if type(value) == v:t_number
    return value
  endif
  if type(value) == v:t_bool
    return value ? 1 : 0
  endif
  if type(value) == v:t_string
    return str2nr(value)
  endif
  return str2nr(string(value))
enddef

legacy def vim9debug#settings#Bool(name: string, default: bool = false): bool
  var value: any = get(g:, VarName(name), null)
  if type(value) == v:t_none
    value = get(DEFAULTS, name, default)
  endif
  if type(value) == v:t_bool
    return value
  endif
  if type(value) == v:t_number
    return value != 0
  endif
  if type(value) == v:t_string
    return value !=# '' && value !=# '0' && value !=# 'false'
  endif
  return default
enddef

legacy def vim9debug#settings#String(name: string, default: string = ''): string
  var value: any = get(g:, VarName(name), null)
  if type(value) == v:t_none
    value = get(DEFAULTS, name, default)
  endif
  if type(value) == v:t_string
    return value
  endif
  if type(value) == v:t_none
    return default
  endif
  return string(value)
enddef

legacy def vim9debug#settings#Dict(name: string, default: dict<any> = {}): dict<any>
  var value: any = get(g:, VarName(name), null)
  if type(value) == v:t_none
    value = get(DEFAULTS, name, default)
  endif
  if type(value) != v:t_dict
    return deepcopy(default)
  endif
  return deepcopy(value)
enddef

legacy def vim9debug#settings#List(name: string, default: list<any> = []): list<any>
  var value: any = get(g:, VarName(name), null)
  if type(value) == v:t_none
    value = get(DEFAULTS, name, default)
  endif
  if type(value) != v:t_list
    return copy(default)
  endif
  return copy(value)
enddef

# Set g:vim9debug_<name> at runtime.
legacy def vim9debug#settings#Set(name: string, value: any): void
  var key = VarName(name)
  g:[key] = value
enddef

# Remove all user overrides, restoring the defaults.
legacy def vim9debug#settings#Reset(): void
  for name in keys(DEFAULTS)
    var varname = VarName(name)
    if exists('g:' .. varname)
      execute 'unlet! g:' .. varname
    endif
  endfor
enddef

# Priority of a sign, taken from the sign_priority option.
legacy def vim9debug#settings#SignPriority(name: string): number
  var priorities: dict<any> = vim9debug#settings#Dict('sign_priority', {})
  var value: any = get(priorities, name, 9)
  if type(value) == v:t_string
    return str2nr(value)
  endif
  if type(value) == v:t_number
    return value
  endif
  return 9
enddef

legacy def vim9debug#settings#Mappings(view: string): dict<any>
  var mappings: dict<any> = vim9debug#settings#Dict('mappings', {})
  return deepcopy(get(mappings, view, {}))
enddef
