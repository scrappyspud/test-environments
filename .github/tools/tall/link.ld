SECTIONS { . = 0; .text : { *(.text.tall_cam_submit) *(.text.tall_proj_build) *(.text.tall_ui_camera) *(.text*) *(.rodata*) *(.data*) *(.bss*) } /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) } }
